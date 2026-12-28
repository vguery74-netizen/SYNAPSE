//
//  Dates.swift
//  PRISM
//
//  Calculs sur les dates au format « aaaa-mm-jj ». Tout passe par le
//  calendrier grégorien à midi, pour qu'un changement d'heure ne décale
//  jamais un jour.
//

import Foundation

nonisolated enum Dates {
    // Les calculs se font sur le numéro du jour (jours écoulés depuis le 1er janvier 1970, calendrier grégorien),
    // sans passer par le calendrier du système : même résultat, pour une fraction du temps. Ces fonctions sont
    // appelées des milliers de fois à chaque affichage.

    /// Numéro du jour d'une date civile (algorithme classique des « jours depuis l'époque »).
    private static func dayNumber(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let shifted = month > 2 ? month - 3 : month + 9
        let dayOfYear = (153 * shifted + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    /// Date civile d'un numéro de jour.
    private static func civil(_ number: Int) -> (year: Int, month: Int, day: Int) {
        let z = number + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let shifted = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * shifted + 2) / 5 + 1
        let month = shifted < 10 ? shifted + 3 : shifted - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }

    /// Numéro du jour pour une année, un mois et un jour quelconques : les dépassements de mois et de jour sont reportés.
    private static func looseDayNumber(year: Int, month: Int, day: Int) -> Int {
        let total = year * 12 + (month - 1)
        let normalYear = total >= 0 ? total / 12 : -((-total + 11) / 12)
        let normalMonth = total - normalYear * 12 + 1
        return dayNumber(year: normalYear, month: normalMonth, day: 1) + day - 1
    }

    /// Numéro du jour d'une date ISO, lue sans contrôle des bornes ; nil si elle n'a pas trois nombres.
    private static func looseDayNumber(_ iso: String) -> Int? {
        let pieces = iso.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard pieces.count == 3 else { return nil }
        return looseDayNumber(year: pieces[0], month: pieces[1], day: pieces[2])
    }

    /// Année, mois (1 à 12) et jour d'une date ISO ; nil si elle est mal formée.
    static func parts(_ iso: String) -> (year: Int, month: Int, day: Int)? {
        let pieces = iso.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard pieces.count == 3, (1...12).contains(pieces[1]), (1...31).contains(pieces[2]) else { return nil }
        return (pieces[0], pieces[1], pieces[2])
    }

    /// Construit une date ISO. Les dépassements sont reportés comme le fait
    /// JavaScript : le « 31 février » devient le 3 mars, le jour 0 est le
    /// dernier jour du mois précédent, le mois 13 est janvier de l'année suivante.
    static func make(year: Int, month: Int, day: Int) -> String {
        let date = civil(looseDayNumber(year: year, month: month, day: day))
        return Formats.isoString(year: date.year, month: date.month, day: date.day)
    }

    static func daysInMonth(year: Int, month: Int) -> Int {
        // Le jour 0 du mois suivant est le dernier jour de celui-ci.
        parts(make(year: year, month: month + 1, day: 0))?.day ?? 30
    }

    static func addDays(_ iso: String, _ count: Int) -> String {
        guard let p = parts(iso) else { return iso }
        return make(year: p.year, month: p.month, day: p.day + count)
    }

    /// Nombre de jours de `from` à `to` (négatif si `to` est avant).
    static func daysBetween(_ from: String, _ to: String) -> Int {
        guard let a = looseDayNumber(from), let b = looseDayNumber(to) else { return 0 }
        return b - a
    }

    /// « aaaa-mm » d'une date.
    static func month(of iso: String) -> String {
        String(iso.prefix(7))
    }

    /// Ajoute des mois à un « aaaa-mm ».
    static func addMonths(_ ym: String, _ count: Int) -> String {
        let pieces = ym.split(separator: "-").compactMap { Int($0) }
        guard pieces.count >= 2 else { return ym }
        let total = pieces[0] * 12 + (pieces[1] - 1) + count
        let year = Int((Double(total) / 12).rounded(.down))
        let month = total - year * 12 + 1
        return String(Formats.isoString(year: year, month: month, day: 1).prefix(7))
    }

    /// Nombre de mois de `from` à `to`, tous deux « aaaa-mm ».
    static func monthsBetween(_ from: String, _ to: String) -> Int {
        let a = from.split(separator: "-").compactMap { Int($0) }
        let b = to.split(separator: "-").compactMap { Int($0) }
        guard a.count >= 2, b.count >= 2 else { return 0 }
        return (b[0] - a[0]) * 12 + (b[1] - a[1])
    }

    /// Lundi de la semaine qui contient cette date.
    static func monday(of iso: String) -> String {
        guard let number = looseDayNumber(iso) else { return iso }
        // Le 1er janvier 1970 était un jeudi : 0 = lundi … 6 = dimanche.
        let fromMonday = ((number + 3) % 7 + 7) % 7
        return addDays(iso, -fromMonday)
    }

    /// Nombre de lundis entre deux dates incluses.
    static func mondays(from start: String, to end: String) -> Int {
        var day = monday(of: start)
        if day < start { day = addDays(day, 7) }
        var count = 0
        while day <= end {
            count += 1
            day = addDays(day, 7)
        }
        return count
    }
}
