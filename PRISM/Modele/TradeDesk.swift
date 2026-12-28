//
//  TradeDesk.swift
//  PRISM
//
//  Le bureau de lecture d'un titre ou d'un indice : tendance par horizon,
//  niveaux clés, et ce qu'auraient donné les signaux sur l'historique connu.
//  Tout repose sur les cours de clôture quotidiens ; rien d'intrajournalier.
//  Un résultat passé ne dit rien du suivant.
//

import Foundation

/// La direction du cours sur un horizon donné.
nonisolated struct HorizonTrend: Identifiable, Equatable, Sendable {
    var title: String
    var sessions: Int
    /// Performance sur l'horizon ; nil si l'historique est trop court.
    var change: Double?
    var id: Int { sessions }

    /// +1, −1, ou 0 quand le mouvement reste sous 1 %.
    var direction: Int {
        guard let change else { return 0 }
        return change > 0.01 ? 1 : (change < -0.01 ? -1 : 0)
    }

    static func all(_ values: [Double]) -> [HorizonTrend] {
        let horizons: [(String, Int)] = [("1 sem.", 5), ("1 mois", 21), ("3 mois", 63), ("6 mois", 126), ("1 an", 252)]
        return horizons.map { title, sessions in
            var change: Double?
            if values.count > sessions, values[values.count - 1 - sessions] > 0 {
                change = values[values.count - 1] / values[values.count - 1 - sessions] - 1
            }
            return HorizonTrend(title: title, sessions: sessions, change: change)
        }
    }
}

/// Un niveau de prix que le cours peut venir tester.
nonisolated struct KeyLevel: Identifiable, Equatable, Sendable {
    var name: String
    var value: Double
    /// Écart au dernier cours : positif si le niveau est au-dessus.
    var distance: Double
    /// Vrai pour la ligne du cours lui-même.
    var isPrice = false
    var id: String { name }

    /// Les niveaux connus, du plus haut au plus bas, avec le cours à sa place parmi eux.
    static func all(_ points: [QuotePoint]) -> [KeyLevel] {
        let values: [Double] = points.map { $0.price }
        guard let last = values.last, last > 0 else { return [] }
        let end = values.count - 1
        var found: [(String, Double?)] = []
        let year = values.suffix(252)
        found.append(("Plus haut d'un an", year.max()))
        found.append(("Plus bas d'un an", year.min()))
        if values.count > 20 {
            let month = values[(end - 20)..<end]
            found.append(("Plus haut de 20 séances", month.max()))
            found.append(("Plus bas de 20 séances", month.min()))
        }
        let bands = Indicators.bollinger(values)
        found.append(("Bande haute de Bollinger", bands.upper[end]))
        found.append(("Bande basse de Bollinger", bands.lower[end]))
        found.append(("Moyenne 20 séances", Indicators.sma(values, 20)[end]))
        found.append(("Moyenne 50 séances", Indicators.sma(values, 50)[end]))
        found.append(("Moyenne 200 séances", Indicators.sma(values, 200)[end]))
        if end >= 1 { found.append(("Clôture précédente", values[end - 1])) }
        var levels: [KeyLevel] = [KeyLevel(name: "Dernier cours", value: last, distance: 0, isPrice: true)]
        for (name, value) in found {
            if let value, value > 0 { levels.append(KeyLevel(name: name, value: value, distance: value / last - 1)) }
        }
        return levels.sorted { $0.value != $1.value ? $0.value > $1.value : ($0.isPrice && !$1.isPrice) }
    }
}

/// Une règle simple, tirée d'un indicateur, que l'on rejoue sur l'historique.
nonisolated enum SignalStrategy: String, CaseIterable, Identifiable, Sendable {
    case buyHold, aboveSMA200, goldenCross, aboveSMA50, macd, score, rsi

    var id: String { rawValue }

    var title: String {
        switch self {
        case .buyHold: return "Acheter et garder"
        case .aboveSMA200: return "Cours au-dessus de la moyenne 200"
        case .goldenCross: return "Moyenne 50 au-dessus de la 200"
        case .aboveSMA50: return "Cours au-dessus de la moyenne 50"
        case .macd: return "MACD au-dessus de son signal"
        case .score: return "Tendance à 3 critères sur 5 ou plus"
        case .rsi: return "RSI : entrée sous 30, sortie au-dessus de 70"
        }
    }

    var rule: String {
        switch self {
        case .buyHold: return "Toujours investi : la référence à battre."
        case .aboveSMA200: return "Investi tant que le cours clôture au-dessus de sa moyenne 200 séances."
        case .goldenCross: return "Investi tant que la moyenne 50 séances est au-dessus de la moyenne 200."
        case .aboveSMA50: return "Investi tant que le cours clôture au-dessus de sa moyenne 50 séances."
        case .macd: return "Investi tant que le MACD est au-dessus de son signal."
        case .score: return "Entrée quand le score de tendance atteint +3, sortie quand il passe sous 0."
        case .rsi: return "Entrée quand le RSI passe sous 30, sortie quand il dépasse 70."
        }
    }
}

/// Le score de tendance de chaque séance, de −5 à +5 ; nil tant que moins de trois critères sont connus.
nonisolated enum TrendScore {
    static func series(_ values: [Double]) -> [Int?] {
        let short = Indicators.sma(values, 20), middle = Indicators.sma(values, 50), long = Indicators.sma(values, 200)
        let strength = Indicators.rsi(values)
        let momentum = Indicators.macd(values)
        var result: [Int?] = []
        for index in values.indices {
            var total = 0, known = 0
            func judge(_ isUp: Bool?) {
                guard let isUp else { return }
                known += 1
                total += isUp ? 1 : -1
            }
            let price = values[index]
            judge(long[index].map { price > $0 })
            judge(middle[index].flatMap { a in long[index].map { a > $0 } })
            judge(short[index].map { price > $0 })
            judge(momentum.line[index].flatMap { a in momentum.signal[index].map { a > $0 } })
            judge(strength[index].map { $0 > 50 })
            result.append(known >= 3 ? total : nil)
        }
        return result
    }
}

/// Ce qu'une règle aurait donné sur l'historique : résultat brut, sans frais ni impôt.
nonisolated struct BacktestResult: Identifiable, Equatable, Sendable {
    var strategy: SignalStrategy
    /// Gain ou perte sur la période, en proportion du capital de départ.
    var total: Double
    var trades: Int
    var wins: Int
    /// Plus forte baisse du capital depuis un sommet, négative ou nulle.
    var maxDrawdown: Double
    /// Part des séances passées investi.
    var exposure: Double
    /// Vrai si une position est encore ouverte à la fin (comptée à son cours du jour).
    var isOpen: Bool
    /// Nombre de séances rejouées.
    var sessions: Int
    var id: String { strategy.rawValue }

    /// Le même résultat ramené à un rythme annuel ; nil sous un an de recul, où il ne voudrait rien dire.
    var annualized: Double? {
        guard sessions >= 252, total > -1 else { return nil }
        return pow(1 + total, 252.0 / Double(sessions)) - 1
    }

    var winRate: Double? { trades > 0 ? Double(wins) / Double(trades) : nil }

    /// Séances d'amorce : les règles à moyenne 200 ne disent rien avant.
    static let warmup = 200

    /// Position voulue à la clôture de chaque séance.
    static func positions(_ strategy: SignalStrategy, _ values: [Double]) -> [Bool] {
        switch strategy {
        case .buyHold:
            return values.map { _ in true }
        case .aboveSMA200:
            let long = Indicators.sma(values, 200)
            return values.indices.map { index in long[index].map { values[index] > $0 } ?? false }
        case .aboveSMA50:
            let middle = Indicators.sma(values, 50)
            return values.indices.map { index in middle[index].map { values[index] > $0 } ?? false }
        case .goldenCross:
            let middle = Indicators.sma(values, 50), long = Indicators.sma(values, 200)
            return values.indices.map { index in
                guard let a = middle[index], let b = long[index] else { return false }
                return a > b
            }
        case .macd:
            let momentum = Indicators.macd(values)
            return values.indices.map { index in
                guard let a = momentum.line[index], let b = momentum.signal[index] else { return false }
                return a > b
            }
        case .score:
            var held = false
            return TrendScore.series(values).map { score in
                if let score {
                    if score >= 3 { held = true } else if score < 0 { held = false }
                }
                return held
            }
        case .rsi:
            var held = false
            return Indicators.rsi(values).map { level in
                if let level {
                    if level < 30 { held = true } else if level > 70 { held = false }
                }
                return held
            }
        }
    }

    /// Rejoue une règle : la position décidée à la clôture d'une séance vaut pour la séance suivante.
    static func run(_ strategy: SignalStrategy, _ values: [Double]) -> BacktestResult? {
        guard values.count > warmup + 20 else { return nil }
        let wanted = positions(strategy, values)
        var equity = 1.0, peak = 1.0, worst = 0.0
        var trades = 0, wins = 0, invested = 0
        var entry: Double?
        let end = values.count - 1
        for index in warmup..<end {
            if wanted[index], entry == nil {
                entry = values[index]
            } else if !wanted[index], let bought = entry {
                trades += 1
                if values[index] > bought { wins += 1 }
                entry = nil
            }
            if wanted[index], values[index] > 0 {
                equity *= values[index + 1] / values[index]
                invested += 1
            }
            peak = max(peak, equity)
            worst = min(worst, equity / peak - 1)
        }
        let isOpen = entry != nil
        if let bought = entry {
            trades += 1
            if values[end] > bought { wins += 1 }
        }
        return BacktestResult(strategy: strategy, total: equity - 1, trades: trades, wins: wins, maxDrawdown: worst,
                              exposure: Double(invested) / Double(max(1, end - warmup)), isOpen: isOpen, sessions: end - warmup)
    }

    /// Toutes les règles, la plus rentable d'abord. Vide si l'historique est trop court.
    /// `last` : ne rejouer que les dernières séances (252 pour un an), l'historique d'avant servant d'amorce.
    static func ranking(_ points: [QuotePoint], last: Int? = nil) -> [BacktestResult] {
        MarketMemo.shared.value("ranking|" + String(last ?? -1) + "|" + MarketMemo.print(points)) { computeRanking(points, last: last) }
    }

    private static func computeRanking(_ points: [QuotePoint], last: Int?) -> [BacktestResult] {
        var values: [Double] = points.map { $0.price }
        if let last, values.count > last + warmup + 1 { values = Array(values.suffix(last + warmup + 1)) }
        return SignalStrategy.allCases.compactMap { run($0, values) }
            .sorted { $0.total != $1.total ? $0.total > $1.total : $0.strategy.rawValue < $1.strategy.rawValue }
    }
}

/// L'aide à la lecture : ce que montre chaque bloc, et les mots du métier.
nonisolated struct GuideEntry: Identifiable, Equatable, Sendable {
    var term: String
    /// Ce que c'est, en une phrase.
    var what: String
    /// Comment le lire.
    var how: String
    var id: String { term }
}

nonisolated enum ReadingGuide {
    static let bias = "Le biais résume cinq critères en un mot. Chaque pastille est un critère : verte s'il joue pour la hausse, rouge pour la baisse. À +3 ou plus le biais est haussier, à −3 ou moins baissier, entre les deux il est indécis. C'est l'état d'aujourd'hui, pas une prévision."
    static let trend = "Chaque case est un horizon : la flèche dit si le cours a monté ou baissé de plus de 1 % sur cette durée. Quand toutes les flèches vont dans le même sens, la tendance est franche ; quand le court terme contredit le long terme, le mouvement est peut-être en train de tourner, ou ce n'est qu'une pause."
    static let levels = "Les niveaux sont rangés du plus haut au plus bas, avec le cours à sa place. Au-dessus du cours, ce sont des résistances : des prix où la hausse a souvent buté. En dessous, des supports. L'écart dit le chemin à parcourir pour les atteindre. Un niveau franchi change souvent de rôle."
    static let signals = "Un signal marque un franchissement récent : deux courbes qui se croisent, un seuil passé. « Haussier » et « baissier » décrivent le sens du mouvement, pas un ordre d'achat ou de vente. « À surveiller » signale un excès, qui peut durer."
    static let backtest = "Chaque ligne rejoue une règle simple sur l'historique connu, face à « Acheter et garder ». Regardez d'abord le repli maximal : c'est ce qu'il aurait fallu supporter. Puis le nombre d'opérations : en dessous d'une dizaine, le résultat tient surtout au hasard. Changez de période : une règle qui ne gagne que sur une seule n'est pas fiable. Les chiffres sont bruts, sans frais, impôt ni dividendes : une règle qui gagne ici peut perdre demain."
    static let indices = "Les indices donnent le climat général. Un titre monte plus facilement quand sa place boursière monte ; un titre qui baisse dans un marché haussier mérite qu'on cherche pourquoi."

    static let glossary: [GuideEntry] = [
        GuideEntry(term: "Cours de clôture", what: "Le dernier prix de la séance.",
                   how: "C'est sur lui que reposent les moyennes, le RSI, le MACD et les figures. PRISM relève aussi l'ouverture, le plus haut, le plus bas et le volume de chaque séance, mais pas le cours en séance."),
        GuideEntry(term: "Chandelier", what: "Le dessin d'une séance : un corps entre l'ouverture et la clôture, deux mèches jusqu'au plus haut et au plus bas.",
                   how: "Vert quand la séance finit plus haut qu'elle n'a commencé, rouge sinon. Une longue mèche montre un prix essayé puis refusé. Quelques formes sont suivies : marteau, avalement, étoile du matin ou du soir, doji."),
        GuideEntry(term: "Sommet, creux marquant", what: "Un point haut ou bas dont le cours s'est éloigné d'au moins le seuil de retournement du titre (entre 4 % et 12 % selon sa nervosité).",
                   how: "Toutes les figures sont construites sur eux. Un sommet n'est connu qu'après coup, une fois le cours redescendu : PRISM ne signale donc jamais une figure avant de pouvoir la connaître."),
        GuideEntry(term: "Ligne de cou", what: "Le niveau qui sépare les deux sommets d'un M, les deux creux d'un W, ou qui joint les creux d'une tête-épaules.",
                   how: "Tant qu'elle tient, la figure n'est qu'une ébauche. C'est son franchissement en clôture qui la valide et donne le signal."),
        GuideEntry(term: "Double sommet (M), double creux (W)", what: "Deux sommets (ou deux creux) à la même hauteur, à 3 % près.",
                   how: "Le M annonce une baisse quand le creux intermédiaire cède ; le W une hausse quand le sommet intermédiaire est repassé. L'objectif théorique est la hauteur de la figure, reportée depuis la ligne de cou."),
        GuideEntry(term: "Tête-épaules", what: "Trois sommets, celui du milieu nettement plus haut ; ou l'inverse, avec trois creux.",
                   how: "Une des figures de retournement les plus suivies. Validée au passage de la ligne de cou ; invalidée si le cours repasse l'épaule droite."),
        GuideEntry(term: "Triangle, canal", what: "Deux droites tracées sur les sommets et sur les creux : elles se rejoignent (triangle) ou restent parallèles (canal).",
                   how: "Un triangle se lit à sa sortie, dans le sens où le cours s'échappe. Un canal donne un signal quand il est quitté à contresens : par le bas s'il montait, par le haut s'il baissait."),
        GuideEntry(term: "Drapeau", what: "Un mouvement vif (le mât), une courte pause resserrée, puis une sortie dans le sens du mât.",
                   how: "Une figure de continuation : la tendance reprend son souffle. L'objectif théorique reporte la hauteur du mât."),
        GuideEntry(term: "Cassure", what: "Une clôture au-delà d'un niveau qui tenait : ligne de cou, bord d'un triangle, plus haut de six mois.",
                   how: "Elle compte davantage quand le volume du jour dépasse nettement l'habitude. Beaucoup de cassures échouent : c'est pourquoi PRISM donne le niveau qui invalide la figure."),
        GuideEntry(term: "Divergence", what: "Le cours fait un nouveau sommet mais pas le RSI (baissière), ou un nouveau creux mais pas le RSI (haussière).",
                   how: "Le mouvement continue, mais avec moins de force : un avertissement plus qu'un signal. Elle peut durer longtemps avant que le cours ne se retourne."),
        GuideEntry(term: "Retracements de Fibonacci", what: "Des niveaux placés à 23,6 %, 38,2 %, 50 %, 61,8 % et 78,6 % du dernier grand mouvement.",
                   how: "Beaucoup d'intervenants y placent leurs ordres, ce qui en fait des zones où le cours hésite souvent. Aucune loi ne l'y oblige."),
        GuideEntry(term: "ATR (amplitude moyenne)", what: "L'ampleur habituelle d'une séance, en euros, sur 14 séances.",
                   how: "Il sert à placer un stop à bonne distance : PRISM le met à deux ATR du cours, assez loin pour ne pas être touché par le bruit d'une séance ordinaire."),
        GuideEntry(term: "ADX, +DI, −DI", what: "L'ADX mesure la force d'une tendance, de 0 à 100, sans dire son sens ; +DI et −DI disent qui domine, acheteurs ou vendeurs.",
                   how: "Sous 20, il n'y a pas de tendance et les signaux de suivi de tendance trompent souvent. Au-dessus de 25, la tendance est installée, dans le sens du DI le plus haut."),
        GuideEntry(term: "Stochastique", what: "La place de la clôture dans la fourchette des 14 dernières séances, de 0 à 100 (%K), et sa moyenne sur 3 séances (%D).",
                   how: "Au-dessus de 80 le cours est en haut de sa fourchette, sous 20 en bas. Le signal suivi est le croisement de %K et %D dans une de ces zones."),
        GuideEntry(term: "Ichimoku", what: "Deux lignes (rapide sur 9 séances, lente sur 26) et un « nuage » projeté 26 séances en avant.",
                   how: "Cours au-dessus du nuage : tendance haussière ; en dessous : baissière ; dedans : indécision. Le nuage sert aussi de support ou de résistance."),
        GuideEntry(term: "SAR parabolique", what: "Un stop suiveur : une suite de points qui se rapprochent du cours à mesure que la tendance dure.",
                   how: "Points sous le cours : tendance haussière. Quand le cours les touche, ils passent de l'autre côté. Il fonctionne mal quand le cours va et vient sans direction."),
        GuideEntry(term: "Volume, OBV", what: "Le nombre de titres échangés dans la séance ; l'OBV l'additionne les jours de hausse et le retranche les jours de baisse.",
                   how: "Un mouvement accompagné de volume est plus crédible. Un cours qui monte alors que l'OBV baisse monte sans conviction."),
        GuideEntry(term: "Force relative", what: "La performance du titre moins celle de son indice, sur trois et six mois.",
                   how: "Positive, le titre fait mieux que le marché. Les titres qui surperforment ont tendance à continuer quelque temps ; ce n'est pas une garantie."),
        GuideEntry(term: "Stop, objectif, gain pour risque", what: "Le stop est le cours où l'on reconnaît s'être trompé ; l'objectif, celui où l'on prend son gain.",
                   how: "Leur rapport dit ce que l'on espère gagner pour un euro risqué. En dessous de 2 pour 1, il faut avoir raison plus d'une fois sur trois pour ne pas perdre."),
        GuideEntry(term: "Moyenne mobile", what: "La moyenne des cours des 20, 50 ou 200 dernières séances.",
                   how: "Elle lisse le bruit. Cours au-dessus : la tendance de cet horizon est haussière. La 200 est la tendance de fond, la 20 le court terme."),
        GuideEntry(term: "Croix dorée, croix de la mort", what: "La moyenne 50 qui passe au-dessus, ou en dessous, de la moyenne 200.",
                   how: "Un signal lent, qui confirme une tendance déjà installée plus qu'il ne l'annonce."),
        GuideEntry(term: "RSI", what: "Un indice de 0 à 100 qui mesure la vitesse des hausses face aux baisses sur 14 séances.",
                   how: "Au-dessus de 70, la hausse a été rapide (surachat) ; sous 30, la baisse a été rapide (survente). Dans une tendance forte, il peut rester longtemps dans l'excès."),
        GuideEntry(term: "MACD", what: "L'écart entre une moyenne rapide (12 séances) et une moyenne lente (26), comparé à sa propre moyenne, le « signal ».",
                   how: "MACD au-dessus de son signal : l'élan accélère à la hausse. Le croisement des deux est le signal le plus suivi, mais il donne de faux départs quand le cours ne va nulle part."),
        GuideEntry(term: "Bandes de Bollinger", what: "Un couloir autour de la moyenne 20 séances, large de deux écarts types de chaque côté.",
                   how: "Le cours y reste la plupart du temps. En sortir signale un mouvement inhabituel ; des bandes qui se resserrent annoncent souvent un mouvement plus ample, sans dire dans quel sens."),
        GuideEntry(term: "Support, résistance", what: "Un prix où le cours a déjà rebondi (support) ou buté (résistance).",
                   how: "Plus un niveau a été testé, plus son franchissement compte."),
        GuideEntry(term: "Repli maximal", what: "La plus forte baisse entre un sommet et le creux qui suit.",
                   how: "Il mesure le pire moment à traverser. Deux règles de même gain ne se valent pas si l'une fait perdre deux fois plus en route."),
        GuideEntry(term: "Volatilité", what: "L'ampleur habituelle des variations quotidiennes, ramenée à l'année.",
                   how: "20 % par an correspond à des séances de l'ordre de 1,3 %. Plus elle est haute, plus les signaux se déclenchent souvent, et à tort."),
        GuideEntry(term: "Taux de réussite", what: "La part des opérations terminées en gain.",
                   how: "Il ne dit rien seul : une règle peut gagner souvent de petites sommes et perdre rarement de grosses.")
    ]
}

// MARK: Alerte de la meilleure règle

/// Ce que dit aujourd'hui la règle qui a le mieux marché sur l'historique d'un titre :
/// vient-elle de valider un achat ou une vente, ou tient-elle sa position depuis longtemps ?
nonisolated struct StrategyAlert: Equatable, Sendable {
    enum Kind: String, Sendable {
        /// La règle vient de passer à l'achat, ou à la vente.
        case buy, sell
        /// Rien de neuf : la règle est investie, ou à l'écart, depuis plus longtemps.
        case holding, waiting
    }

    /// Une bascule de la règle : entrée ou sortie, validée à la clôture de ce jour.
    struct Switch: Identifiable, Equatable, Sendable {
        var date: String
        var price: Double
        var isBuy: Bool
        var id: String { date }
    }

    /// Nombre de séances pendant lesquelles une bascule reste une alerte.
    static let recent = 5

    var strategy: SignalStrategy
    var result: BacktestResult
    /// Le résultat d'« Acheter et garder » sur la même période, pour situer la règle.
    var reference: Double?
    var kind: Kind
    /// Dernière bascule ; nil si la règle n'a jamais bougé.
    var last: Switch?
    /// Séances écoulées depuis la dernière bascule.
    var sessionsAgo: Int

    var isFresh: Bool { kind == .buy || kind == .sell }
    var beatsHolding: Bool { reference.map { result.total > $0 + 0.0005 } ?? true }

    /// Les bascules d'une règle sur une série de cours, de la plus ancienne à la plus récente.
    static func switches(_ strategy: SignalStrategy, points: [QuotePoint]) -> [Switch] {
        let held = BacktestResult.positions(strategy, points.map { $0.price })
        var list: [Switch] = []
        for index in held.indices where index > 0 && held[index] != held[index - 1] {
            list.append(Switch(date: points[index].date, price: points[index].price, isBuy: held[index]))
        }
        return list
    }

    /// `last` : nombre de séances rejouées, comme pour le classement ; nil pour tout l'historique.
    init?(points: [QuotePoint], last: Int? = nil) {
        let known: StrategyAlert? = MarketMemo.shared.value("alert|" + String(last ?? -1) + "|" + MarketMemo.print(points)) {
            StrategyAlert(computing: points, last: last)
        }
        guard let known else { return nil }
        self = known
    }

    private init?(computing points: [QuotePoint], last: Int?) {
        var used = points
        if let last, used.count > last + BacktestResult.warmup + 1 { used = Array(used.suffix(last + BacktestResult.warmup + 1)) }
        let ranking = BacktestResult.ranking(used)
        // « Acheter et garder » ne donne jamais de signal : l'alerte suit la meilleure des autres règles.
        guard let best = ranking.first(where: { $0.strategy != .buyHold }) else { return nil }
        strategy = best.strategy
        result = best
        reference = ranking.first { $0.strategy == .buyHold }?.total
        let moves = StrategyAlert.switches(best.strategy, points: used)
        self.last = moves.last
        if let move = moves.last, let index = used.lastIndex(where: { $0.date == move.date }) {
            sessionsAgo = used.count - 1 - index
            if sessionsAgo <= StrategyAlert.recent { kind = move.isBuy ? .buy : .sell } else { kind = move.isBuy ? .holding : .waiting }
        } else {
            sessionsAgo = used.count
            kind = .waiting
        }
    }

    var title: String {
        switch kind {
        case .buy: return "Signal d'achat validé"
        case .sell: return "Signal de vente validé"
        case .holding: return "La meilleure règle est investie"
        case .waiting: return "La meilleure règle reste à l'écart"
        }
    }

    /// « il y a 2 séances », « à la dernière clôture ».
    var when: String {
        guard last != nil else { return "aucune entrée sur la période" }
        if sessionsAgo == 0 { return "à la dernière clôture" }
        return sessionsAgo == 1 ? "il y a 1 séance" : "il y a \(sessionsAgo) séances"
    }
}
