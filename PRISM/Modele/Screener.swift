//
//  Screener.swift
//  PRISM
//
//  Chercher dans un indice les actions bien orientées : au moins trois
//  critères haussiers sur cinq, et la règle la plus performante sur leur
//  historique actuellement à l'achat.
//

import Foundation

/// Un indice et les actions qui le composent.
nonisolated struct IndexUniverse: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    /// D'où vient la composition, et de quand elle date : elle change plusieurs fois par an.
    var source: String
    var members: [WatchedStock]

    private static func list(_ text: String) -> [WatchedStock] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].isEmpty else { return nil }
            return WatchedStock(ticker: parts[0], name: parts[1])
        }
    }

    private static func sorted(_ members: [WatchedStock]) -> [WatchedStock] {
        members.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static let paris = "relevé du 30 novembre 2026"

    /// Compositions relevées le 30 novembre 2026. À corriger dans l'app quand un indice est révisé.
    /// Les indices de Paris s'emboîtent : SBF 120 = CAC 40 + Next 20 + Mid 60, et All-Tradable = SBF 120 + Small.
    static let builtIn: [IndexUniverse] = [
        IndexUniverse(id: "cac40", name: "CAC 40", source: paris, members: list(IndexLists.cac40)),
        IndexUniverse(id: "next20", name: "CAC Next 20", source: paris, members: list(IndexLists.next20)),
        IndexUniverse(id: "mid60", name: "CAC Mid 60", source: paris, members: list(IndexLists.mid60)),
        IndexUniverse(id: "sbf120", name: "SBF 120", source: paris,
                      members: sorted(list(IndexLists.cac40) + list(IndexLists.next20) + list(IndexLists.mid60))),
        IndexUniverse(id: "small", name: "CAC Small", source: paris, members: list(IndexLists.small)),
        IndexUniverse(id: "alltradable", name: "CAC All-Tradable", source: paris,
                      members: sorted(list(IndexLists.cac40) + list(IndexLists.next20) + list(IndexLists.mid60) + list(IndexLists.small))),
        IndexUniverse(id: "aex", name: "AEX (Amsterdam)", source: paris, members: list(IndexLists.aex)),
        IndexUniverse(id: "bel20", name: "BEL 20 (Bruxelles)", source: paris, members: list(IndexLists.bel20)),
        IndexUniverse(id: "dax", name: "DAX (Francfort)", source: "composition de septembre 2025, Hochtief entré en 2026", members: list("""
        ADS.DE|Adidas
        AIR.PA|Airbus
        ALV.DE|Allianz
        BAS.DE|BASF
        BAYN.DE|Bayer
        BEI.DE|Beiersdorf
        BMW.DE|BMW
        BNR.DE|Brenntag
        CBK.DE|Commerzbank
        CON.DE|Continental
        DTG.DE|Daimler Truck
        DBK.DE|Deutsche Bank
        DB1.DE|Deutsche Börse
        DHL.DE|DHL Group
        DTE.DE|Deutsche Telekom
        EOAN.DE|E.ON
        FRE.DE|Fresenius
        FME.DE|Fresenius Medical Care
        G1A.DE|GEA Group
        HNR1.DE|Hannover Re
        HEI.DE|Heidelberg Materials
        HEN3.DE|Henkel
        HOT.DE|Hochtief
        IFX.DE|Infineon Technologies
        MBG.DE|Mercedes-Benz Group
        MRK.DE|Merck
        MTX.DE|MTU Aero Engines
        MUV2.DE|Munich Re
        QIA.DE|Qiagen
        RHM.DE|Rheinmetall
        RWE.DE|RWE
        SAP.DE|SAP
        G24.DE|Scout24
        SIE.DE|Siemens
        ENR.DE|Siemens Energy
        SHL.DE|Siemens Healthineers
        SY1.DE|Symrise
        VOW3.DE|Volkswagen
        VNA.DE|Vonovia
        ZAL.DE|Zalando
        """)),
        IndexUniverse(id: "stoxx50", name: "Euro Stoxx 50", source: "composition de septembre 2025", members: list("""
        ADS.DE|Adidas
        ADYEN.AS|Adyen
        AD.AS|Ahold Delhaize
        AI.PA|Air Liquide
        AIR.PA|Airbus
        ALV.DE|Allianz
        ABI.BR|Anheuser-Busch InBev
        ARGX.BR|Argenx
        ASML.AS|ASML
        CS.PA|Axa
        BAS.DE|BASF
        BAYN.DE|Bayer
        BBVA.MC|BBVA
        SAN.MC|Banco Santander
        BMW.DE|BMW
        BNP.PA|BNP Paribas
        BN.PA|Danone
        DBK.DE|Deutsche Bank
        DB1.DE|Deutsche Börse
        DHL.DE|DHL Group
        DTE.DE|Deutsche Telekom
        ENEL.MI|Enel
        ENI.MI|Eni
        EL.PA|EssilorLuxottica
        RACE.MI|Ferrari
        RMS.PA|Hermès
        IBE.MC|Iberdrola
        ITX.MC|Inditex
        IFX.DE|Infineon Technologies
        INGA.AS|ING
        ISP.MI|Intesa Sanpaolo
        OR.PA|L'Oréal
        MC.PA|LVMH
        MBG.DE|Mercedes-Benz Group
        MUV2.DE|Munich Re
        NDA-FI.HE|Nordea
        PRX.AS|Prosus
        RHM.DE|Rheinmetall
        SAF.PA|Safran
        SGO.PA|Saint-Gobain
        SAN.PA|Sanofi
        SAP.DE|SAP
        SU.PA|Schneider Electric
        SIE.DE|Siemens
        ENR.DE|Siemens Energy
        TTE.PA|TotalEnergies
        DG.PA|Vinci
        UCG.MI|UniCredit
        VOW3.DE|Volkswagen
        WKL.AS|Wolters Kluwer
        """))
    ]

    /// « AI.PA|Air Liquide », une action par ligne : la forme sous laquelle on corrige une composition.
    static func text(_ members: [WatchedStock]) -> String {
        members.map { $0.ticker + "|" + $0.name }.joined(separator: "\n")
    }

    static func members(from text: String) -> [WatchedStock] {
        var seen: Set<String> = []
        return list(text).compactMap { stock in
            let code = stock.ticker.uppercased()
            guard seen.insert(code).inserted else { return nil }
            return WatchedStock(ticker: code, name: stock.name.isEmpty ? code : stock.name)
        }
    }
}

nonisolated extension Database {
    /// La composition d'un indice : celle que l'on a corrigée, sinon celle fournie avec PRISM.
    func universe(_ id: String) -> IndexUniverse? {
        guard var found = IndexUniverse.builtIn.first(where: { $0.id == id }) else { return nil }
        if case .object(let saved)? = meta("universes"), let text = saved[id]?.text {
            let members = IndexUniverse.members(from: text)
            if !members.isEmpty {
                found.members = members
                found.source = "composition corrigée par vos soins"
            }
        }
        return found
    }

    /// Enregistre une composition corrigée ; un texte vide revient à celle fournie avec PRISM.
    mutating func setUniverse(_ id: String, text: String) {
        var saved: [String: JSONValue] = [:]
        if case .object(let current)? = meta("universes") { saved = current }
        let members = IndexUniverse.members(from: text)
        if members.isEmpty { saved.removeValue(forKey: id) } else { saved[id] = .string(IndexUniverse.text(members)) }
        setMeta("universes", .object(saved))
    }
}

/// Ce que donne une action passée au crible.
nonisolated struct ScreenResult: Identifiable, Equatable, Sendable {
    var ticker: String
    var name: String
    /// Critères haussiers réunis, de −5 à 5.
    var score: Int
    var last: Double?
    var change: Double?
    /// La règle la plus performante sur l'historique, et son état du jour.
    var alert: StrategyAlert?
    var isLikelyPEA: Bool
    var id: String { ticker }

    /// La meilleure règle est-elle à l'achat aujourd'hui (entrée récente, ou position tenue) ?
    var ruleIsLong: Bool { alert?.kind == .buy || alert?.kind == .holding }
}

nonisolated enum Screener {
    /// Places de l'Union européenne et de l'Espace économique européen, d'après le suffixe du code.
    static let europeanSuffixes: Set<String> = ["PA", "AS", "BR", "DE", "F", "MI", "MC", "LS", "HE", "VI", "IR", "ST", "CO", "OL", "AT", "LU", "WA", "PR"]
    /// Actions cotées en Europe mais exclues du PEA : foncières à régime propre, sièges hors d'Europe.
    static let excluded: Set<String> = IndexLists.listedRealEstate.union(IndexLists.outsideEurope)

    /// Indication seulement : le PEA accepte les sociétés dont le siège est dans l'Union ou l'Espace économique
    /// européen et qui y sont soumises à l'impôt sur les sociétés. Le code ne dit que la place de cotation.
    static func isLikelyPEA(_ ticker: String) -> Bool {
        let code = ticker.uppercased()
        guard !excluded.contains(code), let dot = code.lastIndex(of: ".") else { return false }
        return europeanSuffixes.contains(String(code[code.index(after: dot)...]))
    }

    /// Lit une action sur ses cours. nil si l'historique est trop court pour juger (moins d'un an environ).
    static func evaluate(_ stock: WatchedStock, points: [QuotePoint]) -> ScreenResult? {
        guard points.count > BacktestResult.warmup + 20 else { return nil }
        let reading = TechnicalReading(points: points)
        return ScreenResult(ticker: stock.ticker, name: stock.name, score: reading.score, last: reading.last, change: reading.change,
                            alert: StrategyAlert(points: points, last: 1260), isLikelyPEA: isLikelyPEA(stock.ticker))
    }

    /// Les actions retenues : assez de critères haussiers, et la meilleure règle à l'achat. Les signaux d'achat
    /// tout frais d'abord, puis par score, puis par résultat de la règle.
    static func select(_ results: [ScreenResult], minimumScore: Int, onlyPEA: Bool) -> [ScreenResult] {
        results.filter { $0.score >= minimumScore && $0.ruleIsLong && (!onlyPEA || $0.isLikelyPEA) }
            .sorted { a, b in
                let freshA = a.alert?.kind == .buy, freshB = b.alert?.kind == .buy
                if freshA != freshB { return freshA }
                if a.score != b.score { return a.score > b.score }
                let totalA = a.alert?.result.total ?? 0, totalB = b.alert?.result.total ?? 0
                return totalA != totalB ? totalA > totalB : a.name < b.name
            }
    }
}
