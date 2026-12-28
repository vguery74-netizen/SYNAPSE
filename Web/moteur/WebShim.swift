//
//  WebShim.swift
//  Ce que le navigateur n'a pas : le réseau de l'appareil (les cours et l'analyse
//  restent sur le Mac) et les formats d'Apple, refaits ici en français.
//

import Foundation

struct URLRequest {
    var url: URL
    var timeoutInterval: Double
    var httpMethod = "GET"
    var httpBody: Data?
    var headers: [String: String] = [:]
    init(url: URL, timeoutInterval: Double = 60) {
        self.url = url
        self.timeoutInterval = timeoutInterval
    }
    mutating func setValue(_ value: String?, forHTTPHeaderField field: String) { headers[field] = value }
}

class URLResponse {}
final class HTTPURLResponse: URLResponse { var statusCode = 0 }
struct WebUnavailable: Error {}
final class URLSession {
    static let shared = URLSession()
    func data(for request: URLRequest) async throws -> (Data, URLResponse) { throw WebUnavailable() }
    func data(from url: URL) async throws -> (Data, URLResponse) { throw WebUnavailable() }
}

enum WebWidth { case wide, abbreviated, narrow, twoDigits, defaultDigits }

struct WebDateStyle {
    var showsDay = false
    var month: WebWidth?
    var showsYear = false
    var showsWeekday = false
    static var dateTime: WebDateStyle { WebDateStyle() }
    func day(_ width: WebWidth = .wide) -> WebDateStyle { var copy = self; copy.showsDay = true; return copy }
    func month(_ width: WebWidth = .wide) -> WebDateStyle { var copy = self; copy.month = width; return copy }
    func year(_ width: WebWidth = .wide) -> WebDateStyle { var copy = self; copy.showsYear = true; return copy }
    func weekday(_ width: WebWidth = .wide) -> WebDateStyle { var copy = self; copy.showsWeekday = true; return copy }
    func hour(_ width: WebWidth = .wide) -> WebDateStyle { self }
    func minute(_ width: WebWidth = .wide) -> WebDateStyle { self }
    func locale(_ locale: Locale) -> WebDateStyle { self }
}

struct WebNumberStyle {
    var isCurrency = false
    var isPercent = false
    var digits: Int?
    static func currency(code: String) -> WebNumberStyle { WebNumberStyle(isCurrency: true) }
    static var number: WebNumberStyle { WebNumberStyle() }
    static var percent: WebNumberStyle { WebNumberStyle(isPercent: true) }
    func locale(_ locale: Locale) -> WebNumberStyle { self }
    func precision(_ digits: Int) -> WebNumberStyle { var copy = self; copy.digits = digits; return copy }
}

private let webMonths = ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre"]
private let webShortMonths = ["janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août", "sept.", "oct.", "nov.", "déc."]
private let webDays = ["dimanche", "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi"]

extension Date {
    func formatted(_ style: WebDateStyle) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: self)
        var pieces: [String] = []
        if style.showsWeekday { pieces.append(webDays[max(0, min(6, (parts.weekday ?? 1) - 1))]) }
        if style.showsDay { pieces.append((parts.day ?? 1) == 1 && style.month != nil ? "1er" : String(parts.day ?? 1)) }
        if let width = style.month {
            let index = max(0, min(11, (parts.month ?? 1) - 1))
            pieces.append(width == .wide ? webMonths[index] : webShortMonths[index])
        }
        if style.showsYear { pieces.append(String(parts.year ?? 2000)) }
        return pieces.joined(separator: " ")
    }
}

extension Double {
    /// « 1 234,56 € » : espace fine insécable pour les milliers, virgule décimale.
    func formatted(_ style: WebNumberStyle) -> String {
        if style.isPercent { return String(Int((self * 100).rounded())) + " %" }
        let places = style.isCurrency ? 2 : (style.digits ?? 2)
        var scale = 1.0
        for _ in 0..<places { scale *= 10 }
        let scaled = (abs(self) * scale).rounded()
        let whole = Int(scaled / scale)
        let fraction = Int(scaled - Double(whole) * scale)
        var grouped = ""
        for (offset, digit) in String(whole).reversed().enumerated() {
            if offset > 0 && offset % 3 == 0 { grouped = "\u{202F}" + grouped }
            grouped = String(digit) + grouped
        }
        var text = (self < 0 && scaled > 0 ? "-" : "") + grouped
        if places > 0 {
            let digits = String(fraction)
            text += "," + String(repeating: "0", count: max(0, places - digits.count)) + digits
        }
        return style.isCurrency ? text + " €" : text
    }
}

extension TimeZone { static var gmt: TimeZone { TimeZone(secondsFromGMT: 0)! } }
