//
//  Kit.swift
//  PRISM
//
//  Les briques de l'interface : carte, chiffre clé, jauge à crans, et la grille
//  à douze colonnes sur laquelle se posent les modules.
//

import Foundation
import SwiftUI

/// Une carte : un titre discret, une action éventuelle, un contenu.
struct Card<Trailing: View, Content: View>: View {
    var title: String
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                trailing()
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

extension Card where Trailing == EmptyView {
    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, trailing: { EmptyView() }, content: content)
    }
}

/// Un chiffre clé : intitulé, valeur, précision.
struct KeyFigure: View {
    var title: String
    var value: String
    var note: String
    var color: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(note)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

/// Jauge à vingt crans, comme dans Balance : accent, orange à l'approche du plafond, rouge au-delà.
struct NotchGauge: View {
    var ratio: Double
    var isOver = false

    private var color: Color {
        isOver ? .red : (ratio >= 0.85 ? .orange : .accentColor)
    }

    var body: some View {
        let filled = max(0, min(20, Int((ratio * 20).rounded())))
        HStack(spacing: 2) {
            ForEach(0..<20, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(index < filled ? color : Color.primary.opacity(0.1))
                    .frame(height: 8)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(Int((ratio * 100).rounded())) % de l'enveloppe" + (isOver ? ", dépassée" : ""))
    }
}

/// Une ligne d'enveloppe : nom, dépensé sur prévu, jauge.
struct EnvelopeGauge: View {
    var title: String
    var spent: Double
    var envelope: Double
    var note: String?
    /// Dépassement imposé par l'appelant (une enveloppe dont seule la part non récurrente compte).
    var isOver: Bool?

    var body: some View {
        let isOver = self.isOver ?? (envelope > 0 && spent > envelope + 0.004)
        let ratio = envelope > 0 ? spent / envelope : 0
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(Formats.euros(spent) + " sur " + Formats.euros(envelope))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(isOver ? Color.red : Color.secondary)
            }
            NotchGauge(ratio: ratio, isOver: isOver)
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(isOver ? Color.red : Color.secondary)
            }
        }
    }
}

/// Une ligne compacte : intitulé, précision, montant.
struct CompactRow: View {
    var title: String
    var detail: String
    var amount: String
    var isPositive = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(amount)
                .monospacedDigit()
                .foregroundStyle(isPositive ? Color.green : Color.primary)
        }
        .padding(.vertical, 3)
    }
}

/// Grille à douze colonnes : chaque élément occupe `span` colonnes, les lignes se
/// remplissent dans l'ordre, et les cartes d'une même ligne ont la même hauteur.
/// Quand la fenêtre rétrécit, les éléments s'élargissent puis s'empilent.
nonisolated struct SpanGrid: Layout {
    var spacing: CGFloat = 14

    struct SpanKey: LayoutValueKey {
        static let defaultValue = 12
    }

    private func effectiveSpan(_ span: Int, width: CGFloat) -> Int {
        if width < 640 { return 12 }
        if width < 940 { return span <= 6 ? 6 : 12 }
        return max(1, min(12, span))
    }

    private func itemWidth(_ span: Int, total: CGFloat) -> CGFloat {
        let column = (total - spacing * 11) / 12
        return column * CGFloat(span) + spacing * CGFloat(span - 1)
    }

    /// Lignes de la grille : pour chaque ligne, les éléments et leur largeur en colonnes.
    private func rows(_ subviews: Subviews, width: CGFloat) -> [[(index: Int, span: Int)]] {
        var result: [[(index: Int, span: Int)]] = []
        var current: [(index: Int, span: Int)] = []
        var used = 0
        for index in subviews.indices {
            let span = effectiveSpan(subviews[index][SpanKey.self], width: width)
            if used + span > 12, !current.isEmpty {
                result.append(current)
                current = []
                used = 0
            }
            current.append((index, span))
            used += span
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private func height(of row: [(index: Int, span: Int)], _ subviews: Subviews, width: CGFloat) -> CGFloat {
        var tallest: CGFloat = 0
        for item in row {
            let size = subviews[item.index].sizeThatFits(ProposedViewSize(width: itemWidth(item.span, total: width), height: nil))
            tallest = max(tallest, size.height)
        }
        return tallest
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 900
        let lines = rows(subviews, width: width)
        var total: CGFloat = 0
        for line in lines { total += height(of: line, subviews, width: width) }
        total += spacing * CGFloat(max(0, lines.count - 1))
        return CGSize(width: width, height: total)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in rows(subviews, width: bounds.width) {
            let rowHeight = height(of: line, subviews, width: bounds.width)
            var x = bounds.minX
            for item in line {
                let width = itemWidth(item.span, total: bounds.width)
                subviews[item.index].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                           proposal: ProposedViewSize(width: width, height: rowHeight))
                x += width + spacing
            }
            y += rowHeight + spacing
        }
    }
}

extension View {
    /// Largeur de l'élément dans une `SpanGrid`, en colonnes sur douze.
    func gridSpan(_ span: Int) -> some View {
        layoutValue(key: SpanGrid.SpanKey.self, value: span)
    }
}

/// Fond des écrans composés de cartes.
struct CanvasBackground: ViewModifier {
    func body(content: Content) -> some View {
        content.background(Color.primary.opacity(0.04))
    }
}

/// Couleur d'une catégorie : toujours la même pour un nom donné, d'un écran à l'autre.
enum CategoryTint {
    private static let palette: [Color] = [.blue, .orange, .teal, .pink, .indigo, .purple, .brown, .cyan, .mint]

    static func color(for name: String) -> Color {
        var sum = 0
        for scalar in name.unicodeScalars { sum = (sum &* 31 &+ Int(scalar.value)) % 100_003 }
        return palette[sum % palette.count]
    }
}

// MARK: - Briques des écrans refondus

/// Ton d'une pastille ou d'une puce : neutre, bon, à surveiller, mauvais, accent.
enum Tone {
    case neutral, good, warn, bad, accent

    var color: Color {
        switch self {
        case .neutral: return .secondary
        case .good: return .green
        case .warn: return .orange
        case .bad: return .red
        case .accent: return .accentColor
        }
    }
}

/// Pastille d'état : un mot ou deux sur un fond teinté.
struct Pill: View {
    var text: String
    var tone: Tone = .neutral

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .foregroundStyle(tone == .neutral ? Color.secondary : tone.color)
            .background((tone == .neutral ? Color.primary : tone.color).opacity(tone == .neutral ? 0.07 : 0.14), in: Capsule())
    }
}

/// Puce ronde portant un symbole, en tête de ligne.
struct IconChip: View {
    var symbol: String
    var tone: Tone = .accent

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(tone == .neutral ? Color.secondary : tone.color)
            .frame(width: 30, height: 30)
            .background((tone == .neutral ? Color.primary : tone.color).opacity(tone == .neutral ? 0.07 : 0.14), in: Circle())
            .accessibilityHidden(true)
    }
}

/// Petite courbe sans axes : la forme d'une évolution, pas ses valeurs.
struct Sparkline: View {
    var values: [Double]
    var color: Color = .accentColor

    var body: some View {
        GeometryReader { proxy in
            let low: Double = values.min() ?? 0
            let high: Double = values.max() ?? 0
            let range: Double = high - low
            let count: Int = values.count
            Path { path in
                guard count > 1 else { return }
                for index in 0..<count {
                    let x: CGFloat = proxy.size.width * CGFloat(index) / CGFloat(count - 1)
                    let ratio: Double = range > 0 ? (values[index] - low) / range : 0.5
                    let y: CGFloat = 2 + (proxy.size.height - 4) * CGFloat(1 - ratio)
                    if index == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

/// Une ligne de liste : puce, intitulé et précision, un élément libre, montant et précision à droite.
struct LineRow<Tail: View>: View {
    var symbol: String
    var tone: Tone = .accent
    var title: String
    var detail: String
    var amount: String
    var note: String = ""
    var amountColor: Color = .primary
    var isSelected = false
    @ViewBuilder var tail: () -> Tail

    var body: some View {
        HStack(spacing: 12) {
            IconChip(symbol: symbol, tone: tone)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1)
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            tail()
            VStack(alignment: .trailing, spacing: 1) {
                Text(amount).monospacedDigit().foregroundStyle(amountColor)
                if !note.isEmpty {
                    Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, isSelected ? 8 : 0)
        .background(isSelected ? Color.accentColor.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
    }
}

extension LineRow where Tail == EmptyView {
    init(symbol: String, tone: Tone = .accent, title: String, detail: String, amount: String, note: String = "",
         amountColor: Color = .primary, isSelected: Bool = false) {
        self.init(symbol: symbol, tone: tone, title: title, detail: detail, amount: amount, note: note,
                  amountColor: amountColor, isSelected: isSelected, tail: { EmptyView() })
    }
}

/// Barre de progression fine.
struct ThinBar: View {
    var ratio: Double
    var color: Color = .accentColor

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(color).frame(width: max(0, min(1, ratio)) * proxy.size.width)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// Le corps d'un écran refondu : des cartes empilées sur le fond gris, qui défilent.
struct ScreenScroll<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                content()
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .modifier(CanvasBackground())
    }
}

/// Le panneau de détail, à droite de la liste.
struct SidePane<Content: View>: View {
    var title: String
    var subtitle: String
    var onClose: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.title3.weight(.semibold))
                    Spacer(minLength: 8)
                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fermer le détail")
                }
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                content()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 310)
        .background(.background)
    }
}

/// Titre de sous-partie dans un panneau de détail.
struct PaneHeading: View {
    var text: String
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 8)
    }
}

/// Un choix parmi quelques-uns, présenté en carte : titre et précision.
struct ChoiceCard: View {
    var title: String
    var detail: String
    var isOn: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.semibold).foregroundStyle(isOn ? Color.accentColor : Color.primary)
                Text(detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isOn ? Color.accentColor.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(isOn ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: isOn ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Une ligne de réglage : ce que c'est, ce que ça change, et la commande à droite.
struct SettingRow<Control: View>: View {
    var title: String
    var detail: String = ""
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.vertical, 6)
    }
}
