//
//  Formats.swift
//  PRISM
//
//  Affichage des montants et des dates, à la française.
//

import Foundation

nonisolated enum Formats {
    /// Masque tous les montants affichés (réglage « Masquer les montants »).
    nonisolated(unsafe) static var hidesAmounts = false

    /// « 1 234,56 € »
    static func euros(_ amount: Double) -> String {
        if hidesAmounts { return "•••• €" }
        return amount.formatted(.currency(code: "EUR").locale(Locale(identifier: "fr_FR")))
    }

    /// « +1 234,56 € » ou « −1 234,56 € »
    static func signedEuros(_ amount: Double) -> String {
        let text = euros(abs(amount))
        if amount > 0.004 { return "+" + text }
        if amount < -0.004 { return "−" + text }
        return text
    }

    /// Date du jour au format « aaaa-mm-jj », dans le fuseau de l'appareil.
    static func todayISO() -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
        return isoString(year: parts.year ?? 2000, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// Assemble « aaaa-mm-jj » avec les zéros de tête.
    static func isoString(year: Int, month: Int, day: Int) -> String {
        func padded(_ value: Int, _ length: Int) -> String {
            let text = String(value)
            return String(repeating: "0", count: max(0, length - text.count)) + text
        }
        // Cas courant, écrit chiffre à chiffre : cette fonction est appelée des milliers de fois par affichage.
        if (0...9999).contains(year), (0...99).contains(month), (0...99).contains(day) {
            let zero = UInt8(ascii: "0")
            let digits: [UInt8] = [zero + UInt8(year / 1000), zero + UInt8(year / 100 % 10), zero + UInt8(year / 10 % 10), zero + UInt8(year % 10),
                                   UInt8(ascii: "-"), zero + UInt8(month / 10), zero + UInt8(month % 10),
                                   UInt8(ascii: "-"), zero + UInt8(day / 10), zero + UInt8(day % 10)]
            return String(decoding: digits, as: UTF8.self)
        }
        return padded(year, 4) + "-" + padded(month, 2) + "-" + padded(day, 2)
    }

    /// « aaaa-mm-jj » d'une date, dans le fuseau de l'appareil.
    static func iso(from date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return isoString(year: parts.year ?? 2000, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// Lit un montant saisi : « 12,50 », « 1 234.5 », « 42 € », ou un calcul simple : « 12,50+8 », « 3x4,5 ».
    /// Nil si ce n'est ni un nombre ni un calcul.
    static func amount(from text: String) -> Double? {
        // Un nombre se lit exactement comme avant ; le calcul n'est tenté que si ce n'en est pas un.
        plainAmount(from: text) ?? computed(text)
    }

    /// Lit un nombre seul : « 12,50 », « 1 234.5 », « 42 € ».
    static func plainAmount(from text: String) -> Double? {
        let cleaned = text
            .replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: "\u{202F}", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "€", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty, let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }

    /// Montant prêt à être modifié dans un champ : « 12,5 », sans symbole.
    static func editable(_ amount: Double) -> String {
        if amount == 0 { return "" }
        let rounded = (amount * 100).rounded() / 100
        var text = String(rounded)
        if text.hasSuffix(".0") { text.removeLast(2) }
        return text.replacingOccurrences(of: ".", with: ",")
    }

    /// Convertit « aaaa-mm-jj » en date (midi, pour éviter tout glissement de fuseau).
    static func date(fromISO iso: String) -> Date? {
        let pieces = iso.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard pieces.count == 3 else { return nil }
        var parts = DateComponents()
        parts.year = pieces[0]
        parts.month = pieces[1]
        parts.day = pieces[2]
        parts.hour = 12
        return Calendar(identifier: .gregorian).date(from: parts)
    }

    /// « 22 nov. 2026 » ; rend le texte d'origine s'il n'est pas une date.
    static func day(_ iso: String) -> String {
        guard let date = date(fromISO: iso) else { return iso }
        return date.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "fr_FR")))
    }

    /// « dimanche 22 novembre 2026 », pour les en-têtes de jour.
    static func longDay(_ iso: String) -> String {
        guard let date = date(fromISO: iso) else { return iso }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(Locale(identifier: "fr_FR")))
    }

    /// Un nombre avec au plus deux décimales et une virgule : « 3,5 ».
    static func decimal(_ value: Double) -> String {
        let cents = Int((abs(value) * 100).rounded())
        var text = String(cents / 100)
        let rest = cents % 100
        if rest > 0 {
            text += "," + (rest % 10 == 0 ? String(rest / 10) : (rest < 10 ? "0" : "") + String(rest))
        }
        return (value < 0 && cents > 0 ? "−" : "") + text
    }

    /// Une quantité de titres : entière si possible, sinon jusqu'à six décimales (crypto).
    static func quantity(_ value: Double) -> String {
        if abs(value - value.rounded()) < 1e-9 { return String(Int(value.rounded())) }
        var text = String((value * 1_000_000).rounded() / 1_000_000)
        while text.hasSuffix("0") { text.removeLast() }
        return text.replacingOccurrences(of: ".", with: ",")
    }

    /// « nov. 2026 » à partir de « 2026-11 ».
    static func monthLabel(_ month: String) -> String {
        guard let date = date(fromISO: month.prefix(7) + "-01") else { return month }
        return date.formatted(.dateTime.month(.abbreviated).year().locale(Locale(identifier: "fr_FR")))
    }
}
