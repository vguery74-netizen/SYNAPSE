//
//  Decision.swift
//  PRISM
//
//  La synthèse d'un titre : tous les outils votent, chacun avec son poids, et PRISM en
//  tire « achat », « vente » ou « attendre », avec un plan (stop, objectif, rapport gain/risque).
//
//  Les poids et les seuils sont des conventions fixées ici, pas une vérité de marché. Une
//  figure ne pèse que si elle a fait ses preuves sur ce titre. Tout cela décrit le passé des
//  cours : ce n'est pas un conseil d'investissement.
//

import Foundation

/// L'avis d'un outil.
nonisolated struct DecisionVote: Identifiable, Equatable, Sendable {
    var title: String
    var detail: String
    /// +1 : pour l'achat ; −1 : pour la vente ; 0 : neutre (affiché, mais ne pèse pas).
    var direction: Int
    var weight: Double
    var id: String { title + "|" + detail }
}

/// Stop, objectif et rapport gain/risque associés à la décision.
nonisolated struct RiskPlan: Equatable, Sendable {
    var entry: Double
    var stop: Double
    var target: Double
    /// D'où viennent le stop et l'objectif (« deux fois l'amplitude moyenne », « ligne de cou du double creux »…).
    var stopReason: String
    var targetReason: String

    var risk: Double { abs(entry - stop) }
    var reward: Double { abs(target - entry) }
    var ratio: Double? { risk > 0 ? reward / risk : nil }
    var riskShare: Double? { entry > 0 ? risk / entry : nil }
}

/// Les mesures de trader du jour, pour l'affichage.
nonisolated struct TraderGauges: Equatable, Sendable {
    var atr: Double?
    var atrShare: Double?
    var adx: Double?
    var plusDI: Double?
    var minusDI: Double?
    var stochasticK: Double?
    var stochasticD: Double?
    var cloudTop: Double?
    var cloudBottom: Double?
    var ichimokuFast: Double?
    var ichimokuSlow: Double?
    var sar: Double?
    var sarIsLong: Bool?
    var volumeRatio: Double?
    /// Sens du volume cumulé sur vingt séances : +1 il monte, −1 il baisse.
    var obvTrend: Int?
}

nonisolated struct TradeDecision: Sendable {
    enum Verdict: String, Sendable {
        case buy, sell, wait

        var title: String {
            switch self {
            case .buy: return "Achat"
            case .sell: return "Vente"
            case .wait: return "Attendre"
            }
        }
    }

    /// Score à partir duquel la décision bascule, et part minimale des voix qui doit aller dans le même sens.
    static let scoreNeeded = 3.0
    static let agreementNeeded = 0.4

    var verdict: Verdict
    /// Somme des voix : positive pour l'achat, négative pour la vente.
    var score: Double
    /// Poids total des outils qui se prononcent.
    var total: Double
    var votes: [DecisionVote]
    var plan: RiskPlan?
    var gauges: TraderGauges
    var chart: ChartAnalysis
    var candleSignals: [CandleSignal]
    var relative: RelativeStrength?
    /// Vrai si les séances complètes manquent : chandeliers, volume, ATR, ADX, Ichimoku et SAR ne votent pas.
    var lacksSessions: Bool

    var forBuying: [DecisionVote] { votes.filter { $0.direction > 0 && $0.weight > 0 } }
    var forSelling: [DecisionVote] { votes.filter { $0.direction < 0 && $0.weight > 0 } }
    var neutral: [DecisionVote] { votes.filter { $0.direction == 0 || $0.weight == 0 } }

    /// Part des voix qui vont dans le sens de la décision (0 à 1).
    var agreement: Double { total > 0 ? abs(score) / total : 0 }

    var headline: String {
        let buying = forBuying.count
        let selling = forSelling.count
        let counts = String(buying) + " outil" + (buying > 1 ? "s" : "") + " pour l'achat, " + String(selling) + " pour la vente"
        switch verdict {
        case .buy: return "Les outils penchent nettement pour l'achat : " + counts + "."
        case .sell: return "Les outils penchent nettement pour la vente : " + counts + "."
        case .wait: return "Pas de majorité nette : " + counts + "."
        }
    }

    private static func percent(_ value: Double) -> String {
        String(Int((value * 100).rounded())) + " %"
    }

    private static func price(_ value: Double) -> String {
        String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",") + " €"
    }

    /// Nil si l'historique est trop court pour juger (moins d'un an environ).
    init?(candles: [Candle], benchmark: [QuotePoint] = [], benchmarkName: String = "") {
        guard candles.count > BacktestResult.warmup + 20, let today = candles.last, today.close > 0 else { return nil }
        let points = candles.map { QuotePoint(date: $0.date, price: $0.close) }
        let closes = candles.map { $0.close }
        let lastIndex = candles.count - 1
        let reading = TechnicalReading(points: points)
        let analysis = ChartAnalysis(candles: candles)
        let hasSessions = Candle.coverage(candles) >= 0.8
        var list: [DecisionVote] = []

        // 1. La tendance : les cinq critères déjà lus par PRISM.
        let trendWeight = Double(abs(reading.score)) / 5 * 2
        list.append(DecisionVote(title: "Tendance", detail: String(reading.score) + " sur 5 critères haussiers",
                                 direction: abs(reading.score) >= 2 ? (reading.score > 0 ? 1 : -1) : 0, weight: abs(reading.score) >= 2 ? trendWeight : 0))

        // 2. La règle la plus performante sur l'historique du titre.
        if let alert = StrategyAlert(points: points, last: 1260) {
            let isLong = alert.kind == .buy || alert.kind == .holding
            let weight: Double = alert.isFresh ? 2 : (alert.beatsHolding ? 1.5 : 1)
            list.append(DecisionVote(title: "Meilleure règle rejouée", detail: alert.strategy.title + " : " + (isLong ? "à l'achat" : "hors du marché") + ", " + alert.when,
                                     direction: isLong ? 1 : -1, weight: weight))
        }

        // 3. Les figures validées récemment, pesées par ce qu'elles ont donné sur ce titre.
        for pattern in analysis.recent {
            let stats = analysis.stats(for: pattern.kind)
            var weight = 0.75
            if stats.count >= PatternStats.enough, let rate = stats.winRate { weight = stats.isUnreliable ? 0 : 2 * rate }
            list.append(DecisionVote(title: pattern.kind.title, detail: "validée le " + Formats.day(pattern.date) + " ; " + stats.summary
                                        + (stats.isUnreliable ? " : ne pèse pas" : ""),
                                     direction: pattern.direction, weight: weight))
        }

        // 4. Fibonacci : un niveau, pas un vote.
        if let fibonacci = analysis.fibonacci {
            list.append(DecisionVote(title: "Fibonacci", detail: fibonacci.reading(last: today.close), direction: 0, weight: 0))
        }

        // 5. La force relative face à l'indice.
        let strength = RelativeStrength(points: points, index: benchmark, benchmark: benchmarkName)
        if let strength, let gap = strength.half ?? strength.quarter {
            let text = (gap >= 0 ? "+" : "−") + String(Int((abs(gap) * 100).rounded())) + " points face au " + strength.benchmark + " sur six mois"
            list.append(DecisionVote(title: "Force relative", detail: text, direction: gap > 0.05 ? 1 : (gap < -0.05 ? -1 : 0), weight: abs(gap) > 0.05 ? 0.5 : 0))
        }

        var gauges = TraderGauges()
        var signals: [CandleSignal] = []
        if hasSessions {
            let atr = CandleIndicators.atr(candles)
            let adx = CandleIndicators.adx(candles)
            let stochastic = CandleIndicators.stochastic(candles)
            let ichimoku = CandleIndicators.ichimoku(candles)
            let sar = CandleIndicators.parabolicSAR(candles)
            let ratios = CandleIndicators.volumeRatio(candles)
            let obv = CandleIndicators.obv(candles)
            gauges.atr = atr[lastIndex]
            gauges.atrShare = atr[lastIndex].map { $0 / today.close }
            gauges.adx = adx.adx[lastIndex]
            gauges.plusDI = adx.plus[lastIndex]
            gauges.minusDI = adx.minus[lastIndex]
            gauges.stochasticK = stochastic.k[lastIndex]
            gauges.stochasticD = stochastic.d[lastIndex]
            gauges.ichimokuFast = ichimoku.fast[lastIndex]
            gauges.ichimokuSlow = ichimoku.slow[lastIndex]
            if let a = ichimoku.spanA[lastIndex], let b = ichimoku.spanB[lastIndex] {
                gauges.cloudTop = max(a, b)
                gauges.cloudBottom = min(a, b)
            }
            gauges.sar = sar.level[lastIndex]
            gauges.sarIsLong = sar.level[lastIndex] == nil ? nil : sar.isLong[lastIndex]
            gauges.volumeRatio = ratios[lastIndex]
            if lastIndex >= 20, candles.suffix(20).contains(where: { $0.volume > 0 }) {
                gauges.obvTrend = obv[lastIndex] > obv[lastIndex - 20] ? 1 : (obv[lastIndex] < obv[lastIndex - 20] ? -1 : 0)
            }

            // 6. ADX : y a-t-il une tendance, et dans quel sens ?
            if let strengthValue = gauges.adx, let plus = gauges.plusDI, let minus = gauges.minusDI {
                let text = "ADX " + String(Int(strengthValue.rounded())) + ", +DI " + String(Int(plus.rounded())) + ", −DI " + String(Int(minus.rounded()))
                if strengthValue >= 25 {
                    list.append(DecisionVote(title: "Force de la tendance", detail: text + " : tendance installée", direction: plus > minus ? 1 : -1, weight: 1))
                } else {
                    list.append(DecisionVote(title: "Force de la tendance", detail: text + (strengthValue < 20 ? " : pas de tendance" : " : tendance faible"), direction: 0, weight: 0))
                }
            }

            // 7. Ichimoku : le cours face au nuage.
            if let top = gauges.cloudTop, let bottom = gauges.cloudBottom {
                if today.close > top {
                    list.append(DecisionVote(title: "Ichimoku", detail: "cours au-dessus du nuage", direction: 1, weight: 1))
                } else if today.close < bottom {
                    list.append(DecisionVote(title: "Ichimoku", detail: "cours sous le nuage", direction: -1, weight: 1))
                } else {
                    list.append(DecisionVote(title: "Ichimoku", detail: "cours dans le nuage : indécision", direction: 0, weight: 0))
                }
            }

            // 8. SAR parabolique.
            if let level = gauges.sar, let isLong = gauges.sarIsLong {
                list.append(DecisionVote(title: "SAR parabolique", detail: "stop suiveur à " + TradeDecision.price(level) + (isLong ? ", sous le cours" : ", au-dessus du cours"),
                                         direction: isLong ? 1 : -1, weight: 0.5))
            }

            // 9. Stochastique : un croisement en zone extrême.
            if lastIndex >= 1, let k = stochastic.k[lastIndex], let d = stochastic.d[lastIndex], let beforeK = stochastic.k[lastIndex - 1], let beforeD = stochastic.d[lastIndex - 1] {
                let text = "%K " + String(Int(k.rounded())) + ", %D " + String(Int(d.rounded()))
                if beforeK <= beforeD && k > d && min(k, beforeK) < 25 {
                    list.append(DecisionVote(title: "Stochastique", detail: text + " : croisement à la hausse en zone basse", direction: 1, weight: 0.5))
                } else if beforeK >= beforeD && k < d && max(k, beforeK) > 75 {
                    list.append(DecisionVote(title: "Stochastique", detail: text + " : croisement à la baisse en zone haute", direction: -1, weight: 0.5))
                } else {
                    list.append(DecisionVote(title: "Stochastique", detail: text + (k > 80 ? " : zone haute" : (k < 20 ? " : zone basse" : " : zone neutre")), direction: 0, weight: 0))
                }
            }

            // 10. Le volume : confirme-t-il le mouvement du cours ?
            if let trend = gauges.obvTrend, lastIndex >= 20, closes[lastIndex - 20] > 0 {
                let priceTrend = closes[lastIndex] > closes[lastIndex - 20] ? 1 : -1
                if trend != 0 && trend == priceTrend {
                    list.append(DecisionVote(title: "Volume cumulé (OBV)", detail: "le volume accompagne le cours sur vingt séances", direction: trend, weight: 0.5))
                } else if trend != 0 {
                    list.append(DecisionVote(title: "Volume cumulé (OBV)", detail: "le volume ne suit pas le cours sur vingt séances", direction: trend, weight: 0.5))
                }
            }
            if let pattern = analysis.recent.first, let ratio = ratios[pattern.index], ratio >= 1.5 {
                list.append(DecisionVote(title: "Volume de la cassure", detail: "volume " + String(format: "%.1f", ratio).replacingOccurrences(of: ".", with: ",")
                                            + " fois supérieur à l'habitude le jour de « " + pattern.kind.title + " »",
                                         direction: pattern.direction, weight: 0.5))
            }

            // 11. Les chandeliers des trois dernières séances : au plus une voix dans chaque sens.
            signals = CandleSignal.all(candles).filter { $0.index >= lastIndex - 2 }
            for direction in [1, -1] {
                if let signal = signals.last(where: { $0.kind.direction == direction }) {
                    list.append(DecisionVote(title: "Chandeliers", detail: signal.kind.title + " le " + Formats.day(signal.date), direction: direction, weight: 0.5))
                }
            }
        }

        var sum = 0.0
        var weights = 0.0
        for vote in list where vote.direction != 0 {
            sum += Double(vote.direction) * vote.weight
            weights += vote.weight
        }
        let share = weights > 0 ? abs(sum) / weights : 0
        var decided = Verdict.wait
        if sum >= TradeDecision.scoreNeeded && share >= TradeDecision.agreementNeeded { decided = .buy }
        if sum <= -TradeDecision.scoreNeeded && share >= TradeDecision.agreementNeeded { decided = .sell }

        // Le plan : un stop à deux amplitudes moyennes (ou celui de la figure, s'il est plus proche), un objectif
        // tiré de la figure, sinon à deux fois le risque.
        var riskPlan: RiskPlan?
        if decided != .wait {
            let sign: Double = decided == .buy ? 1 : -1
            let reach = gauges.atr.map { $0 * 2 } ?? today.close * analysis.threshold
            var stop = today.close - sign * reach
            var stopReason = gauges.atr == nil ? "le seuil de retournement du titre" : "deux fois l'amplitude moyenne d'une séance (ATR)"
            var target: Double?
            var targetReason = ""
            for pattern in analysis.recent where pattern.direction == (decided == .buy ? 1 : -1) {
                if let level = pattern.stop, (today.close - level) * sign > 0, abs(today.close - level) < abs(today.close - stop) {
                    stop = level
                    stopReason = "le niveau qui invalide « " + pattern.kind.title + " »"
                }
                if target == nil, let goal = pattern.target, (goal - today.close) * sign > 0 {
                    target = goal
                    targetReason = "l'objectif de « " + pattern.kind.title + " » (la hauteur de la figure, reportée depuis la cassure)"
                }
            }
            let risk = abs(today.close - stop)
            if risk > 0 {
                riskPlan = RiskPlan(entry: today.close, stop: stop, target: target ?? today.close + sign * risk * 2,
                                    stopReason: stopReason, targetReason: target == nil ? "deux fois le risque pris" : targetReason)
            }
        }

        verdict = decided
        score = sum
        total = weights
        votes = list
        plan = riskPlan
        self.gauges = gauges
        chart = analysis
        candleSignals = signals
        relative = strength
        lacksSessions = !hasSessions
    }
}
