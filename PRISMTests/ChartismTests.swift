//
//  ChartismTests.swift
//  PRISMTests
//
//  Les séances complètes, les indicateurs de trader, les chandeliers, les figures
//  chartistes et la synthèse achat / vente / attendre.
//

import Foundation
import Testing
@testable import PRISM

struct ChartismTests {

    /// Une suite de jours ouvrés à partir du 3 janvier 2022.
    private func days(_ count: Int) -> [String] {
        var day = "2022-01-03"
        var list: [String] = []
        while list.count < count {
            if Dates.daysBetween(Dates.monday(of: day), day) <= 4 { list.append(day) }
            day = Dates.addDays(day, 1)
        }
        return list
    }

    /// Un cours qui passe en ligne droite d'un point de passage au suivant : (séance, cours).
    private func path(_ stops: [(Int, Double)]) -> [Double] {
        var values: [Double] = []
        for (position, stop) in stops.enumerated().dropFirst() {
            let from = stops[position - 1]
            for index in from.0..<stop.0 {
                values.append(from.1 + (stop.1 - from.1) * Double(index - from.0) / Double(stop.0 - from.0))
            }
        }
        if let last = stops.last { values.append(last.1) }
        return values
    }

    /// Des séances sans mèche autour d'une suite de clôtures : ouverture à la clôture de la veille.
    private func candles(_ closes: [Double], volume: Double = 1000) -> [Candle] {
        let dates = days(closes.count)
        return closes.indices.map { index in
            let open = index > 0 ? closes[index - 1] : closes[index]
            return Candle(date: dates[index], open: open, high: max(open, closes[index]), low: min(open, closes[index]), close: closes[index],
                          volume: volume, isFull: true)
        }
    }

    private func kinds(_ closes: [Double]) -> [ChartPattern.Kind] {
        ChartAnalysis(candles: candles(closes)).patterns.map { $0.kind }
    }

    @Test func sessionsAreStoredAndReadBack() {
        let bars = [DayBar(date: "2026-11-26", open: 45.1, high: 45.9, low: 44.8, volume: 120_000),
                    DayBar(date: "2026-11-27", open: 45.5, high: 46.25, low: 45.4321, volume: 0)]
        #expect(BarArchive.encode(bars) == "2026-11-26:45.1,45.9,44.8,120000;2026-11-27:45.5,46.25,45.4321,0")
        #expect(BarArchive.decode(BarArchive.encode(bars)) == bars)
        // Les entrées illisibles ou incohérentes sont ignorées ; un jour répété garde sa dernière valeur.
        #expect(BarArchive.decode("x;2026-11-26:1,2;2026-11-26:0,2,1,5;2026-11-27:3,4,2,9;2026-11-27:5,6,4,7").map { $0.open } == [5])
        var data = Database.empty(today: "2026-12-01")
        #expect(data.mergeBars([:]) == 0 && data.downloadedBars.isEmpty && data.deepBarTickers.isEmpty)
        #expect(data.mergeBars(["AI.PA": bars]) == 2)
        // Une séance retéléchargée remplace l'ancienne, les autres restent.
        #expect(data.mergeBars(["AI.PA": [DayBar(date: "2026-11-27", open: 45.6, high: 47, low: 45.5, volume: 90_000)]]) == 1)
        #expect(data.downloadedBars["AI.PA"]?.map { $0.high } == [45.9, 47])
        data.markDeepBars(["AI.PA"])
        #expect(data.deepBarTickers == ["AI.PA"])
        // Les séances rejoignent les clôtures ; un jour sans séance connue se réduit à sa clôture.
        _ = data.mergeQuotes(["AI.PA": [QuotePoint(date: "2026-11-26", price: 45.7), QuotePoint(date: "2026-11-27", price: 48), QuotePoint(date: "2026-11-30", price: 46)]])
        let joined = data.candles(for: "AI.PA")
        #expect(joined.map { $0.isFull } == [true, true, false] && joined[0].open == 45.1 && joined[0].volume == 120_000)
        // Une clôture au-dessus du plus haut annoncé relève le plus haut : la séance reste cohérente.
        #expect(joined[1].high == 48 && joined[1].low == 45.5 && joined[2].open == 46 && joined[2].high == 46 && joined[2].volume == 0)
        #expect(Candle.coverage(joined) > 0.6 && Candle.coverage([]) == 0 && data.candles(for: "ABSENT").isEmpty)
        // Les données existantes ne changent pas : l'historique des clôtures est intact.
        #expect(data.quoteSeries["AI.PA"]?.map { $0.price } == [45.7, 48, 46])
    }

    @Test func theSourceGivesFullSessions() throws {
        let json = """
        {"chart":{"result":[{"meta":{"currency":"EUR","gmtoffset":3600},"timestamp":[1764144000,1764230400,1764316800,1764576000],
        "indicators":{"quote":[{"open":[100,101,null,0],"high":[103,104,105,99],"low":[99,100.5,101,97],"close":[102,103,104,98],"volume":[5000,null,7000,100]}]}}]}}
        """
        let result = try QuoteFetcher.parse(Data(json.utf8))
        #expect(result.points.count == 4 && result.currency == "EUR")
        // Séance sans ouverture ou à ouverture nulle : seule la clôture est gardée. Volume absent : zéro.
        #expect(result.bars.count == 2 && result.bars[0].open == 100 && result.bars[0].high == 103 && result.bars[0].volume == 5000)
        #expect(result.bars[1].volume == 0 && result.bars.map { $0.date } == Array(result.points.map { $0.date }.prefix(2)))
        // Une réponse sans détail de séance reste lisible comme avant.
        let plain = try QuoteFetcher.parse(Data("{\"chart\":{\"result\":[{\"meta\":{},\"timestamp\":[1764144000],\"indicators\":{\"quote\":[{\"close\":[10]}]}}]}}".utf8))
        #expect(plain.points.count == 1 && plain.bars.isEmpty)
        // Un plus haut sous la clôture est une séance incohérente : écartée.
        let odd = try QuoteFetcher.parse(Data("{\"chart\":{\"result\":[{\"meta\":{},\"timestamp\":[1764144000],\"indicators\":{\"quote\":[{\"open\":[10],\"high\":[9],\"low\":[8],\"close\":[10],\"volume\":[1]}]}}]}}".utf8))
        #expect(odd.points.count == 1 && odd.bars.isEmpty)
    }

    @Test func traderIndicatorsOnASimpleSeries() {
        // Dix séances identiques : haut 12, bas 10, clôture 11. L'amplitude vraie vaut 2 partout.
        let flat = (0..<40).map { Candle(date: days(40)[$0], open: 11, high: 12, low: 10, close: 11, volume: 100, isFull: true) }
        #expect(CandleIndicators.trueRanges(flat).allSatisfy { $0 == 2 })
        #expect(CandleIndicators.atr(flat)[39] == 2 && CandleIndicators.atr(flat)[13] == nil && CandleIndicators.atr(flat)[14] == 2)
        // Sans mouvement : pas de tendance, stochastique au milieu, volume habituel, OBV immobile.
        #expect(CandleIndicators.adx(flat).adx[39] == 0 && CandleIndicators.stochastic(flat).k[39] == 50 && CandleIndicators.stochastic(flat).d[39] == 50)
        #expect(CandleIndicators.volumeRatio(flat)[39] == 1 && CandleIndicators.volumeRatio(flat)[19] == nil && CandleIndicators.obv(flat)[39] == 0)
        // Une hausse régulière : +DI domine, ADX élevé, stochastique en haut, SAR sous le cours, cours au-dessus du nuage.
        let rising = candles((0..<120).map { 100 + Double($0) })
        let adx = CandleIndicators.adx(rising)
        #expect((adx.adx[119] ?? 0) > 60 && (adx.plus[119] ?? 0) > (adx.minus[119] ?? 100) && adx.minus[119] == 0)
        #expect(CandleIndicators.stochastic(rising).k[119] == 100)
        let sar = CandleIndicators.parabolicSAR(rising)
        #expect(sar.isLong[119] && (sar.level[119] ?? 1000) < 219)
        let cloud = CandleIndicators.ichimoku(rising)
        #expect(cloud.fast[119] == 214.5 && cloud.slow[119] == 206 && (cloud.spanA[119] ?? 0) < 219 && (cloud.spanB[119] ?? 0) < (cloud.spanA[119] ?? 0))
        #expect(cloud.spanA[25] == nil && cloud.spanB[76] == nil && cloud.spanB[77] != nil)
        #expect(CandleIndicators.obv(rising)[119] == 119_000)
        // Une baisse régulière : l'inverse.
        let falling = candles((0..<120).map { 300 - Double($0) })
        #expect((CandleIndicators.adx(falling).minus[119] ?? 0) > (CandleIndicators.adx(falling).plus[119] ?? 100))
        #expect(!CandleIndicators.parabolicSAR(falling).isLong[119] && CandleIndicators.stochastic(falling).k[119] == 0)
        // Trop peu de séances : rien, sans plantage.
        #expect(CandleIndicators.atr([]).isEmpty && CandleIndicators.adx(Array(flat.prefix(5))).adx.allSatisfy { $0 == nil })
        #expect(CandleIndicators.parabolicSAR(Array(flat.prefix(2))).level.allSatisfy { $0 == nil } && CandleIndicators.stochastic([]).k.isEmpty)
    }

    @Test func candlestickFiguresAreRecognised() {
        let dates = days(20)
        func session(_ index: Int, _ open: Double, _ high: Double, _ low: Double, _ close: Double) -> Candle {
            Candle(date: dates[index], open: open, high: high, low: low, close: close, volume: 100, isFull: true)
        }
        // Dix séances de baisse régulière, puis la séance étudiée.
        var down: [Candle] = (0..<10).map { session($0, 100 - Double($0) * 2, 100.5 - Double($0) * 2, 97.5 - Double($0) * 2, 98 - Double($0) * 2) }
        // Marteau : petit corps en haut, longue mèche basse.
        down.append(session(10, 80, 80.2, 76, 79.8))
        #expect(CandleSignal.at(10, down).map { $0.kind } == [.hammer])
        // Avalement haussier : la hausse recouvre le corps de la séance de baisse précédente.
        down[10] = session(10, 79.5, 83, 79.4, 82.8)
        #expect(CandleSignal.at(10, down).map { $0.kind } == [.bullishEngulfing])
        // Étoile du matin : forte baisse, pause, forte hausse.
        down[9] = session(9, 80.1, 80.3, 79.7, 80)
        down[8] = session(8, 86, 86.2, 81.8, 82)
        down[10] = session(10, 80.2, 85.5, 80.1, 85.2)
        #expect(CandleSignal.at(10, down).map { $0.kind }.contains(.morningStar))
        // Dix séances de hausse, puis une étoile filante, un avalement baissier.
        var up: [Candle] = (0..<10).map { session($0, 100 + Double($0) * 2, 102.5 + Double($0) * 2, 99.5 + Double($0) * 2, 102 + Double($0) * 2) }
        up.append(session(10, 120, 124, 119.8, 120.2))
        #expect(CandleSignal.at(10, up).map { $0.kind } == [.shootingStar])
        up[10] = session(10, 120.5, 120.6, 117, 117.2)
        #expect(CandleSignal.at(10, up).map { $0.kind } == [.bearishEngulfing])
        // Doji : ouverture et clôture presque égales, mèches des deux côtés.
        up[10] = session(10, 120, 121.5, 118.5, 120.05)
        #expect(CandleSignal.at(10, up).map { $0.kind } == [.doji])
        // Une séance ordinaire, une séance sans détail, un indice hors limites : rien.
        up[10] = session(10, 120, 122.6, 119.5, 122)
        #expect(CandleSignal.at(10, up).isEmpty && CandleSignal.at(3, up).isEmpty && CandleSignal.at(99, up).isEmpty)
        up[10].isFull = false
        #expect(CandleSignal.at(10, up).isEmpty)
        #expect(CandleSignal.Kind.hammer.direction == 1 && CandleSignal.Kind.eveningStar.direction == -1 && CandleSignal.Kind.doji.direction == 0)
        #expect(CandleSignal.Kind.allCases.allSatisfy { !$0.title.isEmpty && !$0.meaning.isEmpty })
    }

    @Test func pivotsAlternateAndAreKnownOnlyAfterTheTurn() {
        let values = path([(0, 100), (20, 120), (30, 108), (45, 126), (60, 100)])
        let pivots = Swings.pivots(values, threshold: 0.06)
        // Le point de départ compte comme premier creux ; viennent ensuite le sommet, le creux, le sommet.
        #expect(pivots.map { $0.index } == [0, 20, 30, 45] && pivots.map { $0.isHigh } == [false, true, false, true])
        #expect(pivots.map { $0.price } == [100, 120, 108, 126])
        // Un sommet n'est connu qu'une fois le cours redescendu de 6 % : jamais le jour même.
        #expect(pivots.allSatisfy { $0.confirmedAt > $0.index } && pivots[1].confirmedAt == 26)
        #expect(Swings.pivots([1, 2], threshold: 0.06).isEmpty && Swings.pivots(values, threshold: 0).isEmpty)
        #expect(Swings.pivots(Array(repeating: 50, count: 80), threshold: 0.06).isEmpty)
        // Le seuil suit la nervosité du titre, entre 4 % et 12 %.
        #expect(Swings.threshold(Array(repeating: 50, count: 300)) == 0.04 && Swings.threshold([1, 2, 3]) == 0.06)
        #expect(Swings.threshold((0..<300).map { $0 % 2 == 0 ? 100 : 110 }) == 0.12)
    }

    @Test func doubleTopAndDoubleBottom() throws {
        // Hausse, sommet à 120, creux à 108, second sommet à 121, puis cassure du creux.
        let top = path([(0, 80), (220, 100), (240, 120), (252, 108), (264, 121), (280, 100), (300, 98)])
        let analysis = ChartAnalysis(candles: candles(top))
        let figure = try #require(analysis.patterns.first { $0.kind == .doubleTop })
        #expect(figure.direction == -1 && figure.level == 108 && figure.stop == 121)
        // L'objectif : la hauteur de la figure (121 − 108) reportée sous la ligne de cou.
        #expect(abs((figure.target ?? 0) - 95) < 0.001 && figure.marks.map { $0.price } == [120, 108, 121])
        // Validée à la première clôture sous 108, pas avant.
        #expect(top[figure.index] < 108 && top[figure.index - 1] >= 108 && figure.index > 264)
        // Le miroir : baisse, deux creux à 80 et 79,5, cassure du sommet intermédiaire à 90.
        let bottom = path([(0, 130), (220, 105), (240, 80), (252, 90), (264, 79.5), (280, 100), (300, 102)])
        let mirrored = try #require(ChartAnalysis(candles: candles(bottom)).patterns.first { $0.kind == .doubleBottom })
        #expect(mirrored.direction == 1 && mirrored.level == 90 && mirrored.stop == 79.5 && abs((mirrored.target ?? 0) - 100.5) < 0.001)
        // Deux sommets trop inégaux (120 puis 132) ne font pas un double sommet.
        #expect(!kinds(path([(0, 80), (220, 100), (240, 120), (252, 108), (264, 132), (280, 100), (300, 98)])).contains(.doubleTop))
        // Deux sommets égaux, mais le creux n'est jamais cassé : pas de figure.
        #expect(!kinds(path([(0, 80), (220, 100), (240, 120), (252, 108), (264, 121), (275, 110), (300, 135)])).contains(.doubleTop))
    }

    @Test func headAndShoulders() throws {
        let values = path([(0, 70), (200, 90), (215, 110), (225, 100), (240, 125), (255, 101), (268, 111), (290, 85), (300, 84)])
        let figure = try #require(ChartAnalysis(candles: candles(values)).patterns.first { $0.kind == .headShoulders })
        #expect(figure.direction == -1 && figure.marks.map { $0.price } == [110, 100, 125, 101, 111] && figure.stop == 111)
        // La ligne de cou monte légèrement (100 puis 101) : la cassure se lit sur la droite prolongée.
        #expect(figure.level > 101 && figure.level < 103 && values[figure.index] < figure.level)
        // L'objectif : la hauteur de la tête au-dessus de la ligne de cou, reportée sous la cassure.
        #expect((figure.target ?? 0) < 80 && (figure.target ?? 0) > 74)
        let inverse = path([(0, 150), (200, 120), (215, 100), (225, 110), (240, 85), (255, 109), (268, 99), (290, 125), (300, 126)])
        let mirrored = try #require(ChartAnalysis(candles: candles(inverse)).patterns.first { $0.kind == .inverseHeadShoulders })
        #expect(mirrored.direction == 1 && mirrored.stop == 99 && (mirrored.target ?? 0) > 130)
        // Une tête qui ne dépasse pas les épaules n'en est pas une.
        #expect(!kinds(path([(0, 70), (200, 90), (215, 110), (225, 100), (240, 111), (255, 101), (268, 111), (290, 85), (300, 84)])).contains(.headShoulders))
    }

    @Test func trianglesAndChannels() throws {
        // Sommets à 120, creux de plus en plus hauts (100 puis 108) : triangle ascendant, sorti par le haut.
        let ascending = path([(0, 80), (200, 100), (215, 120), (230, 100), (245, 120), (258, 108), (275, 135), (300, 140)])
        let up = try #require(ChartAnalysis(candles: candles(ascending)).patterns.first { $0.kind == .ascendingTriangle })
        #expect(up.direction == 1 && abs(up.level - 120) < 0.5 && ascending[up.index] > 120 && (up.target ?? 0) > 135)
        // Creux à 100, sommets de plus en plus bas (125 puis 114) : triangle descendant, sorti par le bas.
        let descending = path([(0, 140), (200, 125), (215, 100), (230, 125), (245, 100), (258, 114), (275, 88), (300, 85)])
        let down = try #require(ChartAnalysis(candles: candles(descending)).patterns.first { $0.kind == .descendingTriangle })
        #expect(down.direction == -1 && abs(down.level - 100) < 0.5 && (down.target ?? 200) < 90)
        // Sommets qui baissent, creux qui montent : triangle symétrique ; la sortie donne le sens.
        let squeeze = path([(0, 80), (200, 100), (215, 130), (230, 100), (245, 122), (258, 106), (275, 135), (300, 138)])
        let symmetric = try #require(ChartAnalysis(candles: candles(squeeze)).patterns.first { $0.kind == .symmetricalTriangle })
        #expect(symmetric.direction == 1)
        // Canal haussier (sommets et creux montent ensemble) quitté par le bas : signal de vente.
        let channel = path([(0, 70), (200, 90), (215, 110), (230, 100), (245, 120), (258, 110), (264, 116), (285, 90), (300, 88)])
        let broken = try #require(ChartAnalysis(candles: candles(channel)).patterns.first { $0.kind == .risingChannel })
        #expect(broken.direction == -1 && channel[broken.index] < broken.level)
    }

    @Test func flagsBreakoutsAndDivergences() throws {
        // Six mois calmes autour de 100, puis une clôture au-dessus de tout : cassure, une seule fois.
        var calm: [Double] = (0..<260).map { 100 + Double($0 % 7) * 0.3 }
        calm += [103, 104, 105, 106]
        let breaks = ChartAnalysis(candles: candles(calm)).patterns.filter { $0.kind == .breakoutHigh }
        #expect(breaks.count == 1 && breaks[0].index == 260 && breaks[0].direction == 1 && abs(breaks[0].level - 101.8) < 0.001)
        var weak: [Double] = (0..<260).map { 100 - Double($0 % 7) * 0.3 }
        weak += [97, 96]
        #expect(ChartAnalysis(candles: candles(weak)).patterns.filter { $0.kind == .breakdownLow }.map { $0.index } == [260])
        // Drapeau : +20 % en dix séances, huit séances de pause resserrée, puis sortie par le haut.
        let flag = path([(0, 100), (240, 100), (250, 120), (252, 119), (254, 119.5), (256, 118.5), (258, 119), (259, 122), (270, 125)])
        let found = try #require(ChartAnalysis(candles: candles(flag)).patterns.first { $0.kind == .bullFlag })
        #expect(found.direction == 1 && found.index == 259 && (found.target ?? 0) > 138 && (found.stop ?? 0) > 117)
        // Divergence baissière : second sommet plus haut, mais atteint par une hausse bien plus molle (RSI plus bas).
        let diverging = path([(0, 100), (200, 100), (215, 140), (225, 128), (228, 131), (231, 127), (234, 133), (237, 129), (240, 136),
                              (243, 132), (246, 139), (249, 135), (252, 142), (262, 125), (270, 124)])
        let analysis = ChartAnalysis(candles: candles(diverging))
        #expect(analysis.patterns.contains { $0.kind == .bearishDivergence && $0.direction == -1 })
        // Chaque figure porte un titre et une explication.
        #expect(ChartPattern.Kind.allCases.allSatisfy { !$0.title.isEmpty && $0.meaning.count > 40 })
    }

    @Test func pastResultsOfAFigureAreCounted() {
        // Le même double sommet répété cinq fois, chaque fois suivi d'une baisse : cinq cas, cinq réussites.
        var stops: [(Int, Double)] = [(0, 80), (220, 100)]
        var at = 220
        for _ in 0..<5 {
            stops += [(at + 20, 120), (at + 32, 108), (at + 44, 121), (at + 70, 90), (at + 100, 100)]
            at += 100
        }
        let analysis = ChartAnalysis(candles: candles(path(stops)))
        let stats = analysis.stats(for: .doubleTop)
        #expect(stats.count == 5 && stats.wins == 5 && stats.winRate == 1 && stats.isReliable && !stats.isUnreliable && stats.average > 0.05)
        #expect(stats.summary == "5 cas, 100 % dans le bon sens à vingt séances")
        #expect(analysis.stats(for: .bullFlag).count == 0 && analysis.stats(for: .bullFlag).summary == "jamais vue sur ce titre")
        // Une figure trop récente pour être jugée n'entre pas dans le bilan, mais elle est « récente ».
        let fresh = path([(0, 80), (220, 100), (240, 120), (252, 108), (264, 121), (275, 104)])
        let recent = ChartAnalysis(candles: candles(fresh))
        #expect(recent.stats(for: .doubleTop).count == 0 && recent.recent.contains { $0.kind == .doubleTop })
        // Invalidée : le cours est repassé au-dessus des sommets, elle n'est plus d'actualité.
        let undone = path([(0, 80), (220, 100), (240, 120), (252, 108), (264, 121), (270, 105), (280, 125)])
        #expect(!ChartAnalysis(candles: candles(undone)).recent.contains { $0.kind == .doubleTop })
        var few = PatternStats(kind: .doubleTop)
        few.count = 2
        few.wins = 1
        #expect(few.summary.hasSuffix("(trop peu pour juger)") && !few.isReliable && !few.isUnreliable)
    }

    @Test func fibonacciAndRelativeStrength() throws {
        // Grande hausse de 100 à 200, puis repli à 150 : la moitié du mouvement est reprise.
        let values = path([(0, 100), (100, 200), (130, 150)])
        let fibonacci = try #require(ChartAnalysis(candles: candles(values)).fibonacci)
        #expect(fibonacci.isRise && fibonacci.start.price == 100 && fibonacci.end.price == 200 && abs(fibonacci.retraced - 0.5) < 0.001)
        #expect(fibonacci.levels.map { $0.ratio } == [0.236, 0.382, 0.5, 0.618, 0.786])
        #expect(abs(fibonacci.levels[2].price - 150) < 0.001 && abs(fibonacci.levels[1].price - 161.8) < 0.001)
        #expect(fibonacci.reading(last: 150) == "Le cours a repris 50 % de la dernière grande hausse ; niveau le plus proche : 50,0 %.")
        #expect(Fibonacci(values: [1, 2, 3], threshold: 0.06) == nil)
        // L'action gagne 30 % en six mois quand l'indice en gagne 10 : vingt points de mieux.
        let dates = days(200)
        let stock = dates.indices.map { QuotePoint(date: dates[$0], price: $0 < 73 ? 100 : 100 + 30 * Double($0 - 73) / 126) }
        let index = dates.indices.map { QuotePoint(date: dates[$0], price: $0 < 73 ? 1000 : 1000 + 100 * Double($0 - 73) / 126) }
        let strength = try #require(RelativeStrength(points: stock, index: index, benchmark: "CAC 40"))
        #expect(abs((strength.half ?? 0) - 0.2) < 0.001 && (strength.quarter ?? 0) > 0.05 && strength.benchmark == "CAC 40")
        #expect(RelativeStrength(points: stock, index: [], benchmark: "CAC 40") == nil)
    }

    @Test func theDecisionWeighsEveryTool() throws {
        // Une hausse régulière de deux ans : tout penche pour l'achat.
        var climb: [Double] = []
        for index in 0..<520 {
            let wave: Double = 1 + 0.004 * sin(Double(index) / 8)
            climb.append(100 * pow(1.0016, Double(index)) * wave)
        }
        let rising = candles(climb)
        let buy = try #require(TradeDecision(candles: rising))
        #expect(buy.verdict == .buy && buy.score >= 3 && buy.agreement >= 0.4 && !buy.lacksSessions)
        #expect(buy.forBuying.count > buy.forSelling.count && buy.headline.contains("pour l'achat"))
        // Le plan : stop sous le cours, objectif au-dessus, au moins deux fois le risque quand il n'y a pas de figure.
        let plan = try #require(buy.plan)
        #expect(plan.stop < plan.entry && plan.target > plan.entry && (plan.ratio ?? 0) > 0 && (plan.riskShare ?? 1) < 0.2)
        #expect(buy.gauges.atr != nil && buy.gauges.adx != nil && buy.gauges.cloudTop != nil && buy.gauges.sarIsLong == true)
        // Une hausse suivie d'une chute prolongée : vente, stop au-dessus du cours.
        var slide: [Double] = []
        for index in 0..<520 {
            if index < 300 { slide.append(100 + Double(index) * 0.2) } else { slide.append(160 * pow(0.994, Double(index - 300))) }
        }
        let falling = candles(slide)
        let sell = try #require(TradeDecision(candles: falling))
        let sellPlan = try #require(sell.plan)
        #expect(sell.verdict == .sell && sell.score <= -3 && sellPlan.stop > sellPlan.entry && sellPlan.target < sellPlan.entry)
        // Un cours immobile : aucune majorité, pas de plan.
        let flat = candles(Array(repeating: 100, count: 520))
        let wait = try #require(TradeDecision(candles: flat))
        #expect(wait.verdict == .wait && wait.plan == nil && wait.headline.hasPrefix("Pas de majorité nette"))
        // Sans séances complètes (clôtures seules) : les outils qui en dépendent se taisent, la décision reste possible.
        let closesOnly = rising.map { Candle(date: $0.date, open: $0.close, high: $0.close, low: $0.close, close: $0.close, volume: 0, isFull: false) }
        let partial = try #require(TradeDecision(candles: closesOnly))
        #expect(partial.lacksSessions && partial.gauges.atr == nil && partial.candleSignals.isEmpty)
        #expect(!partial.votes.contains { $0.title == "Ichimoku" || $0.title == "SAR parabolique" || $0.title == "Chandeliers" })
        #expect(partial.votes.contains { $0.title == "Tendance" } && partial.votes.contains { $0.title == "Meilleure règle rejouée" })
        // Historique trop court : pas de décision.
        #expect(TradeDecision(candles: Array(rising.prefix(150))) == nil && TradeDecision(candles: []) == nil)
        // Une figure qui a échoué par le passé sur ce titre ne pèse pas.
        var unreliable = PatternStats(kind: .doubleTop)
        unreliable.count = 6
        unreliable.wins = 1
        #expect(unreliable.isUnreliable && !unreliable.isReliable)
        #expect(TradeDecision.Verdict.buy.title == "Achat" && TradeDecision.Verdict.sell.title == "Vente" && TradeDecision.Verdict.wait.title == "Attendre")
    }
}
