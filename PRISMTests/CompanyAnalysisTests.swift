//
//  CompanyAnalysisTests.swift
//  PRISMTests
//
//  L'analyse d'une société par l'IA : le dossier envoyé et la lecture de la réponse.
//

import Foundation
import Testing
@testable import PRISM

struct CompanyAnalysisTests {

    private func reading() -> TechnicalReading {
        var points: [QuotePoint] = []
        var day = "2025-01-01"
        var value = 100.0
        for _ in 0..<300 {
            points.append(QuotePoint(date: day, price: value))
            day = Dates.addDays(day, 1)
            value *= 1.003
        }
        return TechnicalReading(points: points)
    }

    @Test func formatsPercentAndLevels() {
        #expect(MarketFormat.percent(0.0321) == "+3,2 %" && MarketFormat.percent(-0.008) == "−0,8 %")
        #expect(MarketFormat.percent(0) == "0,0 %" && MarketFormat.percent(nil) == "—" && MarketFormat.percent(0.12345, digits: 2) == "+12,35 %")
        #expect(MarketFormat.level(1234.5) == "1234,50" && MarketFormat.level(nil) == "—")
    }

    @Test func briefCarriesPublicFactsOnly() {
        let prompt = CompanyBrief.prompt(name: "Air Liquide", ticker: "EPA:AI", reading: reading(), today: "2026-11-26")
        #expect(prompt.contains("« Air Liquide » (code AI.PA)") && prompt.contains("2026-11-26"))
        for heading in ["SYNTHÈSE", "ACTUALITÉ DE LA SOCIÉTÉ", "CONTEXTE EXTERNE", "RÉSULTATS ET SITUATION FINANCIÈRE", "AVIS DES ANALYSTES", "LECTURE TECHNIQUE", "RISQUES ET POINTS À SURVEILLER"] {
            #expect(prompt.contains(heading), "rubrique absente : \(heading)")
        }
        #expect(prompt.contains("Tendance technique : haussière (score 5 sur 5)") && prompt.contains("RSI 14 : 100"))
        #expect(prompt.contains("sans dire d'acheter ni de vendre"))
        #expect(CompanyBrief.technical(TechnicalReading(points: [])) == "Aucun cours relevé.")
    }

    @Test func requestTargetsTheMessagesAPIWithWebSearch() throws {
        let conversation = AIAnalysis.Conversation(prompt: "Analyse", model: "claude-sonnet-5-5", maxSearches: 6)
        let request = conversation.request(apiKey: "sk-test")
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages" && request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "sk-test")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        let body = try #require(try JSONSerialization.jsonObject(with: conversation.body) as? [String: Any])
        #expect(body["model"] as? String == "claude-sonnet-5-5" && body["max_tokens"] as? Int == 4096)
        let tools = try #require(body["tools"] as? [[String: Any]])
        #expect(tools.count == 1 && tools[0]["type"] as? String == "web_search_20250305" && tools[0]["name"] as? String == "web_search")
        #expect(tools[0]["max_uses"] as? Int == 6)
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.count == 1 && messages[0]["role"] as? String == "user" && messages[0]["content"] as? String == "Analyse")
    }

    @Test func readsTextCitationsAndPauses() throws {
        var conversation = AIAnalysis.Conversation(prompt: "Analyse", model: "m")
        let first = """
        {"content":[{"type":"text","text":"SYNTHÈSE\\n"},
          {"type":"server_tool_use","id":"s1","name":"web_search","input":{"query":"x"}},
          {"type":"web_search_tool_result","tool_use_id":"s1","content":[{"type":"web_search_result","url":"https://a.example/1","title":"A"}]}],
         "stop_reason":"pause_turn"}
        """
        #expect(try conversation.absorb(Data(first.utf8), status: 200))
        // La relance renvoie ce que le service avait commencé.
        let again = try #require(try JSONSerialization.jsonObject(with: conversation.body) as? [String: Any])
        let messages = try #require(again["messages"] as? [[String: Any]])
        #expect(messages.count == 2 && messages[1]["role"] as? String == "assistant")
        #expect((messages[1]["content"] as? [[String: Any]])?.count == 3)
        let second = """
        {"content":[{"type":"text","text":"La société va bien.","citations":[
            {"type":"web_search_result_location","url":"https://b.example/2","title":"B","cited_text":"…"},
            {"type":"web_search_result_location","url":"https://b.example/2","title":"B","cited_text":"…"}]},
          {"type":"text","text":" Fin."}],"stop_reason":"end_turn"}
        """
        #expect(try !conversation.absorb(Data(second.utf8), status: 200))
        let result = try conversation.result(ticker: "EPA:AI", date: "2026-11-26")
        #expect(result.text == "SYNTHÈSE\nLa société va bien. Fin." && result.model == "m")
        #expect(result.sources == [StoredAnalysis.Source(title: "B", url: "https://b.example/2")])
        // Sans citation dans le texte, les pages consultées servent de sources.
        var plain = AIAnalysis.Conversation(prompt: "Analyse", model: "m")
        _ = try plain.absorb(Data(first.replacingOccurrences(of: "pause_turn", with: "end_turn").utf8), status: 200)
        #expect(try plain.result(ticker: "x", date: "d").sources.map { $0.url } == ["https://a.example/1"])
    }

    @Test func reportsServiceErrors() {
        var conversation = AIAnalysis.Conversation(prompt: "Analyse", model: "m")
        let refused = #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#
        #expect(throws: AIAnalysis.Failure.service("invalid x-api-key")) { _ = try conversation.absorb(Data(refused.utf8), status: 401) }
        #expect(throws: AIAnalysis.Failure.service("erreur 529")) { _ = try conversation.absorb(Data("surcharge".utf8), status: 529) }
        #expect(throws: AIAnalysis.Failure.unreadable) { _ = try conversation.absorb(Data("{}".utf8), status: 200) }
        #expect(throws: AIAnalysis.Failure.empty) { _ = try conversation.result(ticker: "x", date: "d") }
        #expect(AIAnalysis.Failure.missingKey.errorDescription?.contains("Réglages") == true)
    }

    @Test func analysisIsStoredPerTicker() {
        var database = Database.empty(today: "2026-11-26")
        #expect(database.analysis(for: "EPA:AI") == nil)
        let first = StoredAnalysis(ticker: "EPA:AI", date: "2026-11-26", model: "m", text: "Texte\nsur deux lignes",
                                   sources: [StoredAnalysis.Source(title: "Un « titre »", url: "https://a.example/?q=1&r=2")])
        database.saveAnalysis(first)
        #expect(database.analysis(for: "EPA:AI") == first)
        var newer = first
        newer.date = "2026-12-01"
        newer.sources = []
        database.saveAnalysis(newer)
        #expect(database.analysis(for: "EPA:AI") == newer && database.analysis(for: "EPA:OR") == nil)
    }
}
