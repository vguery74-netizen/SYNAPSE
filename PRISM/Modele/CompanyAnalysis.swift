//
//  CompanyAnalysis.swift
//  PRISM
//
//  L'analyse d'une société par l'IA : le dossier qu'on lui confie, l'appel au
//  service (API Anthropic, avec recherche sur le web), la lecture de sa réponse.
//  Rien ne part sans un geste : l'analyse se lance à la main, titre par titre.
//  Seuls le nom du titre, son code et des indicateurs tirés de cours publics
//  sont envoyés ; aucune donnée du portefeuille.
//

import Foundation

nonisolated enum MarketFormat {
    /// « +3,2 % », « −0,8 % », « — » si la valeur manque.
    static func percent(_ value: Double?, digits: Int = 1) -> String {
        guard let value else { return "—" }
        let scale = pow(10.0, Double(digits))
        let rounded = (value * 100 * scale).rounded() / scale
        let sign = rounded > 0 ? "+" : (rounded < 0 ? "−" : "")
        return sign + String(format: "%.\(digits)f", abs(rounded)).replacingOccurrences(of: ".", with: ",") + " %"
    }

    /// Un niveau de cours ou d'indice : deux décimales, virgule française.
    static func level(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",")
    }
}

nonisolated enum CompanyBrief {
    /// Le résumé technique joint au dossier.
    static func technical(_ reading: TechnicalReading) -> String {
        guard reading.count > 0 else { return "Aucun cours relevé." }
        var lines: [String] = []
        lines.append("Dernier cours : " + MarketFormat.level(reading.last) + (reading.lastDate.map { " (" + $0 + ")" } ?? ""))
        lines.append("Performances : 1 mois " + MarketFormat.percent(reading.month) + ", 3 mois " + MarketFormat.percent(reading.quarter)
                     + ", 6 mois " + MarketFormat.percent(reading.half) + ", 1 an " + MarketFormat.percent(reading.year))
        lines.append("Moyennes mobiles : 20 séances " + MarketFormat.level(reading.sma20) + ", 50 séances " + MarketFormat.level(reading.sma50)
                     + ", 200 séances " + MarketFormat.level(reading.sma200))
        lines.append("RSI 14 : " + (reading.rsi.map { String(Int($0.rounded())) } ?? "—") + " ; MACD " + MarketFormat.level(reading.macd)
                     + " contre signal " + MarketFormat.level(reading.macdSignal))
        lines.append("Plus haut et plus bas d'un an : " + MarketFormat.level(reading.high) + " et " + MarketFormat.level(reading.low)
                     + " ; repli depuis le plus haut " + MarketFormat.percent(reading.drawdown)
                     + " ; volatilité annualisée " + MarketFormat.percent(reading.volatility).replacingOccurrences(of: "+", with: ""))
        lines.append("Tendance technique : " + reading.trend.title + " (score \(reading.score) sur 5)")
        for signal in reading.signals.prefix(6) {
            lines.append("Signal du " + signal.date + " : " + signal.title)
        }
        return lines.joined(separator: "\n")
    }

    /// La demande complète, à envoyer à l'API ou à coller dans Claude.
    static func prompt(name: String, ticker: String, reading: TechnicalReading, today: String) -> String {
        let code = MarketIndex.isIndex(ticker) ? ticker : QuoteFetcher.symbol(for: ticker)
        return """
        Nous sommes le \(today). Analyse la société cotée « \(name) » (code \(code)) pour un investisseur particulier français qui détient ou envisage ce titre sur plusieurs mois à plusieurs années.

        Cherche sur le web des informations récentes et datées, puis rédige en français, en texte simple sans Markdown, avec ces rubriques dont le titre figure seul sur sa ligne, en majuscules :

        SYNTHÈSE
        Cinq lignes au plus : où en est la société, ce qui joue pour elle, ce qui joue contre.

        ACTUALITÉ DE LA SOCIÉTÉ
        Annonces, résultats publiés, changements de direction, opérations, contrats, litiges des derniers mois.

        CONTEXTE EXTERNE
        Secteur, concurrents, réglementation, conjoncture et taux, dans la mesure où ils pèsent sur ce titre.

        RÉSULTATS ET SITUATION FINANCIÈRE
        Derniers comptes publiés : chiffre d'affaires, marge, résultat, dette, trésorerie, dividende, prévisions de la société. Donne la date et la période de chaque chiffre.

        AVIS DES ANALYSTES
        Consensus, objectifs de cours, révisions récentes, avec leur date et leur auteur quand ils sont connus. Signale les désaccords.

        LECTURE TECHNIQUE
        Commente brièvement les indicateurs fournis ci-dessous, sans les recalculer.

        RISQUES ET POINTS À SURVEILLER
        Ce qui pourrait infirmer chaque lecture, et les prochaines échéances (publications, assemblée, décisions attendues).

        Règles : distingue les faits des opinions ; cite la source et la date de chaque information ; écris « non trouvé » plutôt que de supposer ; présente les arguments pour et contre sans dire d'acheter ni de vendre. Vise 600 à 900 mots.

        Indicateurs techniques calculés sur les cours de clôture :
        \(technical(reading))
        """
    }
}

/// Une analyse rendue par l'IA.
nonisolated struct StoredAnalysis: Equatable, Sendable {
    struct Source: Equatable, Sendable, Identifiable {
        var title: String
        var url: String
        var id: String { url }
    }

    var ticker: String
    var date: String
    var model: String
    var text: String
    var sources: [Source]
}

nonisolated enum AIAnalysis {
    static let endpoint = "https://api.anthropic.com/v1/messages"
    static let apiVersion = "2023-06-01"
    static let defaultModel = "claude-sonnet-5-5"
    /// Compte du trousseau où la clé est rangée.
    static let keyAccount = "anthropic-api-key"

    enum Failure: LocalizedError, Equatable {
        case missingKey
        case service(String)
        case unreadable
        case empty

        var errorDescription: String? {
            switch self {
            case .missingKey: return "Aucune clé API n'est enregistrée. Renseignez-la dans Réglages › Analyse par l'IA."
            case .service(let message): return "Le service a refusé la demande : " + message
            case .unreadable: return "Réponse illisible du service."
            case .empty: return "Le service n'a rendu aucun texte."
            }
        }
    }

    /// Une conversation avec le service : la demande, puis ce qu'il rend, en une ou plusieurs fois.
    struct Conversation {
        var model: String
        var maxSearches: Int
        private var messages: [[String: Any]]
        private(set) var text = ""
        private(set) var sources: [StoredAnalysis.Source] = []
        /// Sources vues dans les résultats de recherche, gardées si le texte n'en cite aucune.
        private var searched: [StoredAnalysis.Source] = []

        init(prompt: String, model: String, maxSearches: Int = 8) {
            self.model = model
            self.maxSearches = maxSearches
            messages = [["role": "user", "content": prompt]]
        }

        /// Le corps de la prochaine requête.
        var body: Data {
            let tool: [String: Any] = ["type": "web_search_20250305", "name": "web_search", "max_uses": maxSearches]
            let object: [String: Any] = ["model": model, "max_tokens": 4096, "messages": messages, "tools": [tool]]
            return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        }

        func request(apiKey: String) -> URLRequest {
            var request = URLRequest(url: URL(string: AIAnalysis.endpoint)!, timeoutInterval: 180)
            request.httpMethod = "POST"
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue(AIAnalysis.apiVersion, forHTTPHeaderField: "anthropic-version")
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.httpBody = body
            return request
        }

        private static func add(_ source: StoredAnalysis.Source, to list: inout [StoredAnalysis.Source]) {
            if !source.url.isEmpty, !list.contains(where: { $0.url == source.url }) { list.append(source) }
        }

        /// Lit une réponse. Rend vrai si le service s'est interrompu en cours de route et attend d'être relancé.
        mutating func absorb(_ data: Data, status: Int) throws -> Bool {
            guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                if status != 200 { throw Failure.service("erreur \(status)") }
                throw Failure.unreadable
            }
            if let error = root["error"] as? [String: Any] {
                throw Failure.service((error["message"] as? String) ?? "erreur \(status)")
            }
            guard status == 200, let content = root["content"] as? [[String: Any]] else {
                throw status == 200 ? Failure.unreadable : Failure.service("erreur \(status)")
            }
            for block in content {
                let type = block["type"] as? String
                if type == "text", let piece = block["text"] as? String {
                    text += piece
                    for citation in (block["citations"] as? [[String: Any]]) ?? [] {
                        Conversation.add(StoredAnalysis.Source(title: (citation["title"] as? String) ?? "", url: (citation["url"] as? String) ?? ""), to: &sources)
                    }
                } else if type == "web_search_tool_result" {
                    for result in (block["content"] as? [[String: Any]]) ?? [] {
                        Conversation.add(StoredAnalysis.Source(title: (result["title"] as? String) ?? "", url: (result["url"] as? String) ?? ""), to: &searched)
                    }
                }
            }
            if (root["stop_reason"] as? String) == "pause_turn" {
                messages.append(["role": "assistant", "content": content])
                return true
            }
            return false
        }

        /// Le résultat final. Lève une erreur si aucun texte n'a été rendu.
        func result(ticker: String, date: String) throws -> StoredAnalysis {
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { throw Failure.empty }
            return StoredAnalysis(ticker: ticker, date: date, model: model, text: cleaned, sources: sources.isEmpty ? Array(searched.prefix(12)) : sources)
        }
    }
}

nonisolated extension Database {
    /// La dernière analyse enregistrée pour un titre.
    func analysis(for ticker: String) -> StoredAnalysis? {
        guard let record = otherSheets["Analyses"]?.records.first(where: { $0["id"]?.text == ticker }),
              let text = record["text"]?.text, let date = record["date"]?.text else { return nil }
        var sources: [StoredAnalysis.Source] = []
        if let raw = record["sources"]?.text, let list = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [[String: String]] {
            sources = list.map { StoredAnalysis.Source(title: $0["title"] ?? "", url: $0["url"] ?? "") }
        }
        return StoredAnalysis(ticker: ticker, date: date, model: record["model"]?.text ?? "", text: text, sources: sources)
    }

    /// Enregistre l'analyse d'un titre ; elle remplace la précédente.
    mutating func saveAnalysis(_ analysis: StoredAnalysis) {
        let list: [[String: String]] = analysis.sources.map { ["title": $0.title, "url": $0.url] }
        let sources = (try? JSONSerialization.data(withJSONObject: list)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        upsertRow(sheet: "Analyses", columns: ["id", "date", "model", "text", "sources"], id: analysis.ticker,
                  values: ["date": .string(analysis.date), "model": .string(analysis.model), "text": .string(analysis.text), "sources": .string(sources)])
    }
}
