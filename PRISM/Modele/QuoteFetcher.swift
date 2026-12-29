//
//  QuoteFetcher.swift
//  PRISM
//
//  Téléchargement des cours. Source : le service de graphiques de Yahoo Finance,
//  gratuit et sans clé, mais non officiel : il peut changer ou s'arrêter sans
//  préavis. La saisie manuelle d'un cours reste donc toujours possible.
//  Seul le code du titre est envoyé ; aucune donnée personnelle ne sort de l'app.
//

import Foundation

nonisolated enum QuoteFetcher {
    struct Result: Sendable {
        var points: [QuotePoint]
        /// Devise de cotation annoncée par la source.
        var currency: String?
        /// Le reste de chaque séance (ouverture, plus haut, plus bas, volume), quand la source le donne.
        var bars: [DayBar] = []
        var extras = Extras()
    }

    enum Failure: LocalizedError {
        case unknownSymbol(String)
        case unreadable
        case http(Int)

        var errorDescription: String? {
            switch self {
            case .unknownSymbol(let code): return "code inconnu de la source (" + code + ")"
            case .unreadable: return "réponse illisible"
            case .http(let status): return "refus de la source (erreur \(status))"
            }
        }
    }

    /// Suffixe Yahoo de chaque place de cotation, d'après le préfixe utilisé dans Balance.
    private static let exchanges: [String: String] = [
        "EPA": ".PA", "AMS": ".AS", "EBR": ".BR", "ELI": ".LS", "ETR": ".DE", "FRA": ".F", "BIT": ".MI",
        "BME": ".MC", "LON": ".L", "SWX": ".SW", "VIE": ".VI", "STO": ".ST", "CPH": ".CO", "HEL": ".HE",
        "NASDAQ": "", "NYSE": "", "NYSEARCA": "", "NYSEAMERICAN": ""
    ]

    /// « EPA:AI » devient « AI.PA », « CURRENCY:BTCEUR » devient « BTC-EUR ».
    static func symbol(for ticker: String) -> String {
        let pieces = ticker.uppercased().split(separator: ":", maxSplits: 1).map { String($0) }
        guard pieces.count == 2 else { return ticker.uppercased() }
        // Un indice est suivi sous son code de la source, tel quel : « INDEX:^FCHI » devient « ^FCHI ».
        if pieces[0] == "INDEX" { return pieces[1] }
        if pieces[0] == "CURRENCY" {
            let pair = pieces[1]
            guard pair.count > 3 else { return pair }
            return String(pair.dropLast(3)) + "-" + String(pair.suffix(3))
        }
        guard let suffix = exchanges[pieces[0]] else { return pieces[1] }
        return pieces[1].replacingOccurrences(of: ".", with: "-") + suffix
    }

    /// Ce que la source annonce en plus des cours.
    struct Extras: Equatable, Sendable {
        /// Dividende par action, dans la devise de cotation, au jour du détachement.
        var dividends: [QuotePoint] = []
        /// Titres nouveaux pour un ancien, au jour de la division.
        var splits: [QuotePoint] = []
        var kind: String?
        var exchange: String?
    }

    private static func day(_ seconds: Double, offset: Double) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let parts = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: seconds + offset))
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        return Formats.isoString(year: year, month: month, day: day)
    }

    static func extras(_ data: Data) -> Extras {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data), let result = root["chart"]?["result"]?.items.first else { return Extras() }
        let meta = result["meta"], offset = meta?["gmtoffset"]?.number ?? 0
        func list(_ name: String, _ read: (JSONValue) -> Double?) -> [QuotePoint] {
            guard case .object(let entries)? = result["events"]?[name] else { return [] }
            var days: [String: Double] = [:]
            for entry in entries.values {
                if let seconds = entry["date"]?.number, let date = day(seconds, offset: offset), let value = read(entry), value > 0 { days[date] = value }
            }
            return days.keys.sorted().map { QuotePoint(date: $0, price: days[$0] ?? 0) }
        }
        return Extras(dividends: list("dividends") { $0["amount"]?.number },
                      splits: list("splits") { entry in
                          guard let new = entry["numerator"]?.number, let old = entry["denominator"]?.number, old > 0 else { return nil }
                          return new / old
                      },
                      kind: meta?["instrumentType"]?.text, exchange: meta?["fullExchangeName"]?.text ?? meta?["exchangeName"]?.text)
    }

    /// Lit la réponse de la source : un cours de clôture par jour.
    static func parse(_ data: Data) throws -> Result {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data) else { throw Failure.unreadable }
        guard let result = root["chart"]?["result"]?.items.first else {
            if let code = root["chart"]?["error"]?["code"]?.text { throw Failure.unknownSymbol(code) }
            throw Failure.unreadable
        }
        let stamps = result["timestamp"]?.items ?? []
        let quote = result["indicators"]?["quote"]?.items.first
        let closes = quote?["close"]?.items ?? []
        let opens = quote?["open"]?.items ?? []
        let highs = quote?["high"]?.items ?? []
        let lows = quote?["low"]?.items ?? []
        let volumes = quote?["volume"]?.items ?? []
        let offset = result["meta"]?["gmtoffset"]?.number ?? 0
        var byDay: [String: Double] = [:]
        var barsByDay: [String: DayBar] = [:]
        for (index, stamp) in stamps.enumerated() where index < closes.count {
            guard let seconds = stamp.number, let close = closes[index].number, close > 0 else { continue }
            // Le jour est celui de la place de cotation, pas celui de l'appareil.
            let date = Date(timeIntervalSince1970: seconds + offset)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            guard let year = parts.year, let month = parts.month, let day = parts.day else { continue }
            let iso = Formats.isoString(year: year, month: month, day: day)
            byDay[iso] = close
            // La séance complète n'est gardée que si elle est cohérente : tout est positif, et le plus haut
            // et le plus bas encadrent l'ouverture et la clôture (à un millième près, pour les arrondis).
            barsByDay[iso] = nil
            if index < opens.count, index < highs.count, index < lows.count,
               let open = opens[index].number, let high = highs[index].number, let low = lows[index].number,
               open > 0, low > 0, high >= low, high >= max(open, close) * 0.999, low <= min(open, close) * 1.001 {
                let volume = index < volumes.count ? (volumes[index].number ?? 0) : 0
                barsByDay[iso] = DayBar(date: iso, open: open, high: high, low: low, volume: max(0, volume))
            }
        }
        return Result(points: byDay.keys.sorted().map { QuotePoint(date: $0, price: byDay[$0] ?? 0) },
                      currency: result["meta"]?["currency"]?.text,
                      bars: barsByDay.keys.sorted().compactMap { barsByDay[$0] })
    }

    /// Années d'historique demandées au premier téléchargement d'un titre.
    static let deepYears = 20

    /// La période demandée : vingt ans la première fois, les trois derniers mois ensuite.
    static func query(deep: Bool, now: Date) -> String {
        guard deep else { return "?range=3mo&interval=1d" }
        let end = Int(now.timeIntervalSince1970)
        let start = end - deepYears * 366 * 86_400
        return "?period1=\(start)&period2=\(end)&interval=1d"
    }

    /// Télécharge les cours quotidiens. `deep` : tout l'historique sur vingt ans ; sinon les trois derniers mois.
    static func request(_ url: URL, timeout: Double) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        return request
    }

    static func fetch(ticker: String, deep: Bool = true) async throws -> Result {
        let code = symbol(for: ticker).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ticker
        guard let url = URL(string: "https://query1.finance.yahoo.com/v8/finance/chart/" + code + query(deep: deep, now: Date()) + "&events=div%2Csplit") else {
            throw Failure.unreadable
        }
        let (data, response) = try await URLSession.shared.data(for: request(url, timeout: deep ? 45 : 20))
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200, status != 404 { throw Failure.http(status) }
        var result = try parse(data)
        result.extras = extras(data)
        return result
    }
}

/// La conversion en euros d'un titre coté dans une autre devise, au taux de clôture de chaque jour.
nonisolated enum Conversion {
    /// Le code du taux : combien d'unités de la devise pour un euro. La livre est souvent cotée en pence.
    static func rateTicker(_ currency: String) -> String? {
        if currency == "EUR" { return nil }
        let code = currency == "GBp" || currency == "GBX" ? "GBP" : currency.uppercased()
        return code.count == 3 ? "EUR" + code + "=X" : nil
    }
    static func unit(_ currency: String) -> Double { currency == "GBp" || currency == "GBX" ? 100 : 1 }

    /// Le taux de chaque jour demandé, ou celui du dernier jour connu avant lui. Un jour antérieur au premier taux est laissé de côté.
    static func rates(for dates: [String], in rates: [QuotePoint], currency: String) -> [String: Double] {
        var result: [String: Double] = [:], cursor = 0, level: Double?
        for date in dates.sorted() {
            while cursor < rates.count, rates[cursor].date <= date { level = rates[cursor].price; cursor += 1 }
            if let level, level > 0 { result[date] = 1 / (level * unit(currency)) }
        }
        return result
    }

    static func euros(_ points: [QuotePoint], rates: [QuotePoint], currency: String) -> [QuotePoint] {
        let factors = Conversion.rates(for: points.map { $0.date }, in: rates, currency: currency)
        return points.compactMap { point in factors[point.date].map { QuotePoint(date: point.date, price: point.price * $0) } }
    }

    static func euros(_ bars: [DayBar], rates: [QuotePoint], currency: String) -> [DayBar] {
        let factors = Conversion.rates(for: bars.map { $0.date }, in: rates, currency: currency)
        return bars.compactMap { bar in factors[bar.date].map { DayBar(date: bar.date, open: bar.open * $0, high: bar.high * $0, low: bar.low * $0, volume: bar.volume) } }
    }
}
