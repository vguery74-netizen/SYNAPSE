//
//  AIClient.swift
//  PRISM
//
//  L'appel au service d'analyse. Il n'est jamais lancé d'office : seulement
//  quand on le demande pour un titre.
//

import Foundation

enum AIClient {
    /// Envoie le dossier et rend l'analyse. Relance au plus trois fois si le service s'interrompt en cours de route.
    static func analyse(prompt: String, ticker: String, model: String, today: String) async throws -> StoredAnalysis {
        guard let key = Keychain.read(AIAnalysis.keyAccount) else { throw AIAnalysis.Failure.missingKey }
        var conversation = AIAnalysis.Conversation(prompt: prompt, model: model)
        var rounds = 0
        while rounds < 4 {
            rounds += 1
            let request = conversation.request(apiKey: key)
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let wantsMore = try conversation.absorb(data, status: status)
            if !wantsMore { break }
        }
        return try conversation.result(ticker: ticker, date: today)
    }
}
