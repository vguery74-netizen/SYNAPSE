//
//  ChartAnalysisView.swift
//  PRISM
//
//  La synthèse d'un titre (achat, vente ou attendre, avec les outils pour et contre
//  et le plan de risque), puis le détail : figures, chandeliers, mesures de trader.
//

import Foundation
import SwiftUI

/// Une ligne « pour » ou « contre » de la synthèse.
private struct VoteRow: View {
    var vote: DecisionVote

    var body: some View {
        let tint: Color = vote.direction > 0 && vote.weight > 0 ? Color.green : (vote.direction < 0 && vote.weight > 0 ? Color.red : Color.secondary)
        let symbol: String = vote.direction > 0 && vote.weight > 0 ? "arrow.up.right" : (vote.direction < 0 && vote.weight > 0 ? "arrow.down.right" : "minus")
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: symbol).font(.caption).foregroundStyle(tint).frame(width: 14).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(vote.title).font(.callout).fontWeight(.medium)
                Text(vote.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

/// La décision du jour : le verdict, ce qui le porte, ce qui le contredit, et le plan.
struct DecisionCard: View {
    var name: String
    var decision: TradeDecision

    private var tint: Color {
        switch decision.verdict {
        case .buy: return Color.green
        case .sell: return Color.red
        case .wait: return Color.secondary
        }
    }

    private var symbol: String {
        switch decision.verdict {
        case .buy: return "arrow.up.circle.fill"
        case .sell: return "arrow.down.circle.fill"
        case .wait: return "pause.circle.fill"
        }
    }

    @ViewBuilder
    private func column(_ title: String, _ votes: [DecisionVote], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if votes.isEmpty {
                Text(empty).font(.caption).foregroundStyle(.tertiary)
            }
            ForEach(votes) { vote in
                VoteRow(vote: vote)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func planRow(_ plan: RiskPlan) -> some View {
        let ratio: String = plan.ratio.map { Formats.decimal($0) + " pour 1" } ?? "—"
        let share: String = plan.riskShare.map { MarketFormat.percent($0) } ?? "—"
        HStack(alignment: .top, spacing: 18) {
            KeyFigure(title: "Stop", value: MarketFormat.level(plan.stop), note: plan.stopReason, color: Color.red)
            KeyFigure(title: "Objectif", value: MarketFormat.level(plan.target), note: plan.targetReason, color: Color.green)
            KeyFigure(title: "Gain pour risque", value: ratio, note: "risque de " + share + " du cours si le stop est touché")
        }
    }

    var body: some View {
        let color: Color = tint
        let strength: String = String(Int((decision.agreement * 100).rounded())) + " % des voix dans le même sens"
        Card(title: "Décision du jour") {
            Text(strength).font(.callout).foregroundStyle(.secondary)
        } content: {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: symbol).font(.system(size: 34, weight: .semibold)).foregroundStyle(color).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(decision.verdict.title).font(.system(size: 28, weight: .bold)).foregroundStyle(decision.verdict == .wait ? Color.primary : color)
                    Text(name + " · " + decision.headline).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(color.opacity(decision.verdict == .wait ? 0.05 : 0.12), in: RoundedRectangle(cornerRadius: 12))
            if let plan = decision.plan {
                planRow(plan)
            }
            HStack(alignment: .top, spacing: 18) {
                column("Pour l'achat", decision.forBuying, empty: "Aucun outil.")
                column("Pour la vente", decision.forSelling, empty: "Aucun outil.")
                column("Sans avis", decision.neutral, empty: "—")
            }
            if decision.lacksSessions {
                Text("Les séances complètes de ce titre ne sont pas encore relevées : chandeliers, volume, ATR, ADX, Ichimoku et SAR ne votent pas. « Mettre à jour les cours » les télécharge.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Chaque outil vote avec un poids fixé par PRISM ; une figure ne pèse que selon ce qu'elle a donné par le passé sur ce titre. Cette synthèse décrit le passé des cours et ne dit rien de la santé de l'entreprise : ce n'est pas un conseil d'achat ou de vente.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Le détail : figures validées récemment, bilan des figures sur l'historique, chandeliers, mesures de trader.
struct FiguresCard: View {
    var decision: TradeDecision
    var candles: [Candle]

    private func detail(_ pattern: ChartPattern) -> String {
        var text: String = "Validée le " + Formats.day(pattern.date) + " au passage de " + MarketFormat.level(pattern.level) + "."
        if let target = pattern.target { text += " Objectif théorique : " + MarketFormat.level(target) + "." }
        if let stop = pattern.stop { text += " Invalidée " + (pattern.direction > 0 ? "sous " : "au-dessus de ") + MarketFormat.level(stop) + "." }
        return text
    }

    @ViewBuilder
    private func patternRow(_ pattern: ChartPattern) -> some View {
        let stats: PatternStats = decision.chart.stats(for: pattern.kind)
        let isBuy: Bool = pattern.direction > 0
        let text: String = detail(pattern)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(pattern.kind.title).fontWeight(.semibold)
                Pill(text: isBuy ? "Achat" : "Vente", tone: isBuy ? .good : .bad)
                if stats.isReliable { Pill(text: "A fait ses preuves", tone: .accent) }
                if stats.isUnreliable { Pill(text: "Peu fiable sur ce titre", tone: .warn) }
                Spacer(minLength: 0)
            }
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Text("Sur ce titre : " + stats.summary + ".").font(.caption).foregroundStyle(.secondary)
            Text(pattern.kind.meaning).font(.caption).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    private func gauge(_ value: Double?, digits: Int = 0) -> String {
        guard let value else { return "—" }
        return digits == 0 ? String(Int(value.rounded())) : Formats.decimal(value)
    }

    private var adxNote: String {
        guard let adx = decision.gauges.adx else { return "" }
        if adx >= 25 { return (decision.gauges.plusDI ?? 0) > (decision.gauges.minusDI ?? 0) ? "tendance haussière installée" : "tendance baissière installée" }
        return adx >= 20 ? "tendance faible" : "pas de tendance"
    }

    private var cloudValue: String {
        guard let top = decision.gauges.cloudTop, let bottom = decision.gauges.cloudBottom, let last = candles.last?.close else { return "—" }
        return last > top ? "Au-dessus" : (last < bottom ? "En dessous" : "Dans le nuage")
    }

    private var cloudNote: String {
        guard let top = decision.gauges.cloudTop, let bottom = decision.gauges.cloudBottom else { return "" }
        return "nuage de " + MarketFormat.level(bottom) + " à " + MarketFormat.level(top)
    }

    private var stochasticNote: String {
        guard let k = decision.gauges.stochasticK else { return "" }
        return k > 80 ? "zone haute (au-dessus de 80)" : (k < 20 ? "zone basse (sous 20)" : "zone neutre")
    }

    private var volumeNote: String {
        var text: String = "par rapport à la moyenne de 20 séances"
        if let trend = decision.gauges.obvTrend, trend != 0 { text += trend > 0 ? " ; volume cumulé en hausse" : " ; volume cumulé en baisse" }
        return text
    }

    @ViewBuilder
    private var gauges: some View {
        let values: TraderGauges = decision.gauges
        SpanGrid(spacing: 14) {
            KeyFigure(title: "Amplitude moyenne (ATR)", value: MarketFormat.level(values.atr),
                      note: values.atrShare.map { MarketFormat.percent($0) + " du cours par séance" } ?? "").gridSpan(3)
            KeyFigure(title: "Force de la tendance (ADX)", value: gauge(values.adx), note: adxNote).gridSpan(3)
            KeyFigure(title: "Stochastique", value: gauge(values.stochasticK), note: stochasticNote).gridSpan(3)
            KeyFigure(title: "Ichimoku", value: cloudValue, note: cloudNote).gridSpan(3)
            KeyFigure(title: "SAR parabolique", value: MarketFormat.level(values.sar),
                      note: values.sarIsLong.map { $0 ? "stop suiveur sous le cours" : "stop suiveur au-dessus du cours" } ?? "").gridSpan(3)
            KeyFigure(title: "Volume du jour", value: values.volumeRatio.map { "× " + Formats.decimal($0) } ?? "—", note: volumeNote).gridSpan(3)
        }
    }

    var body: some View {
        let recent: [ChartPattern] = decision.chart.recent
        let tally: [PatternStats] = ChartPattern.Kind.allCases.map { decision.chart.stats(for: $0) }.filter { $0.count > 0 }
        let threshold: String = MarketFormat.percent(decision.chart.threshold, digits: 0)
        Card(title: "Figures et outils de trader") {
            Text("sommets et creux à " + threshold + " près").font(.caption).foregroundStyle(.secondary)
        } content: {
            Text("Figures validées ces quinze dernières séances").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if recent.isEmpty {
                Text("Aucune figure en cours de validité. Les figures passées sont tracées sur le graphique (« Indicateurs » › « Figures »).")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(recent) { pattern in
                patternRow(pattern)
            }
            if !decision.candleSignals.isEmpty {
                Divider()
                Text("Chandeliers des trois dernières séances").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(decision.candleSignals) { signal in
                    let direction: Int = signal.kind.direction
                    HStack(alignment: .top, spacing: 8) {
                        Pill(text: signal.kind.title, tone: direction > 0 ? .good : (direction < 0 ? .bad : .neutral))
                        Text(Formats.day(signal.date) + " : " + signal.kind.meaning).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let fibonacci = decision.chart.fibonacci {
                Divider()
                Text("Retracements de Fibonacci").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(fibonacci.reading(last: candles.last?.close ?? 0)).font(.callout).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    ForEach(fibonacci.levels) { level in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(level.title).font(.caption).foregroundStyle(.secondary)
                            Text(MarketFormat.level(level.price)).font(.callout).monospacedDigit()
                        }
                    }
                }
            }
            if !decision.lacksSessions {
                Divider()
                Text("Mesures de trader").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                gauges
            }
            if !tally.isEmpty {
                Divider()
                Text("Ce que chaque figure a donné sur ce titre, vingt séances après sa validation")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(tally, id: \.kind) { stats in
                    HStack(spacing: 8) {
                        Text(stats.kind.title).frame(maxWidth: .infinity, alignment: .leading)
                        Text(String(stats.count) + " cas").monospacedDigit().foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
                        Text(stats.winRate.map { MarketFormat.percent($0, digits: 0) } ?? "—").monospacedDigit()
                            .foregroundStyle(stats.isReliable ? Color.green : (stats.isUnreliable ? Color.red : Color.primary))
                            .frame(width: 60, alignment: .trailing)
                        Text(MarketFormat.percent(stats.average)).monospacedDigit().foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
                    }
                    .font(.callout)
                }
                Text("Colonnes : nombre de cas, part de réussites, variation moyenne dans le sens annoncé. Moins de quatre cas ne permettent pas de juger.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
