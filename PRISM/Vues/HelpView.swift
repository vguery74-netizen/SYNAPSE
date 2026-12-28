//
//  HelpView.swift
//  PRISM
//
//  Le panneau d'aide : une recherche dans les réponses, les questions de
//  l'écran ouvert, et le circuit découverte.
//

import Foundation
import SwiftUI

struct HelpPanel: View {
    var screen: AppSection
    /// Étape où le circuit a été laissé.
    var resumeStep: Int
    var onOpen: (AppSection) -> Void
    var onTour: (Int) -> Void
    var onClose: () -> Void
    @State private var query = ""
    @State private var openID: String?

    private func row(_ topic: HelpTopic) -> some View {
        let isOpen: Bool = openID == topic.id
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                openID = isOpen ? nil : topic.id
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(topic.question)
                        .fontWeight(isOpen ? .semibold : .regular)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen {
                Text(topic.answer)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let link = topic.link, let section = AppSection(rawValue: link), section != screen {
                    Button(topic.linkTitle ?? ("Ouvrir " + section.title)) { onOpen(section) }
                        .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func block(_ title: String, _ topics: [HelpTopic]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)
            ForEach(topics) { topic in
                Divider()
                row(topic)
            }
        }
    }

    private var tourCard: some View {
        let canResume: Bool = resumeStep > 0 && resumeStep < Tour.steps.count
        let detail: String = canResume ? "\(Tour.steps.count) étapes · reprise à l'étape \(resumeStep + 1)" : "\(Tour.steps.count) étapes · 2 minutes"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "play.circle")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Circuit découverte").fontWeight(.semibold)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
            }
            HStack {
                Button(canResume ? "Reprendre" : "Commencer") { onTour(canResume ? resumeStep : 0) }
                    .buttonStyle(.borderedProminent)
                if canResume {
                    Button("Depuis le début") { onTour(0) }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }

    var body: some View {
        let trimmed: String = query.trimmingCharacters(in: .whitespaces)
        let results: [HelpTopic] = HelpLibrary.search(trimmed, screen: screen.rawValue)
        let here: [HelpTopic] = HelpLibrary.topics(for: screen.rawValue)
        let popular: [HelpTopic] = HelpLibrary.popular.filter { topic in !here.contains { $0.id == topic.id } }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Aide").font(.headline)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Fermer l'aide")
            }
            TextField("Posez votre question", text: $query, prompt: Text("ex. pourquoi mon reste a baissé"))
                .textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !trimmed.isEmpty {
                        if results.isEmpty {
                            Text("Aucune réponse ne correspond. Essayez d'autres mots : « enveloppe », « charge fixe », « prêt », « pointer ».")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        } else {
                            block("Réponses", results)
                        }
                    } else {
                        if !here.isEmpty { block("Sur cet écran : " + screen.title, here) }
                        if !popular.isEmpty { block("Les plus consultées", popular) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            tourCard
            Text("Tout est dans l'application : vos questions ne quittent pas ce Mac.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .onChange(of: query) { _, _ in
            openID = HelpLibrary.search(query, screen: screen.rawValue).first?.id
        }
    }
}

/// La bulle du circuit découverte, posée sur l'écran qu'elle présente.
struct TourCard: View {
    var step: TourStep
    var count: Int
    var onPrevious: () -> Void
    var onNext: () -> Void
    var onQuit: () -> Void

    var body: some View {
        let isLast: Bool = step.id >= count - 1
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Étape \(step.id + 1) sur \(count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tint)
                Spacer(minLength: 8)
                HStack(spacing: 3) {
                    ForEach(0..<count, id: \.self) { index in
                        Capsule()
                            .fill(index <= step.id ? Color.accentColor : Color.primary.opacity(0.15))
                            .frame(width: 14, height: 4)
                    }
                }
                .accessibilityHidden(true)
            }
            Text(step.title).font(.headline)
            Text(step.text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Quitter le circuit", action: onQuit)
                    .buttonStyle(.link)
                Spacer(minLength: 8)
                if step.id > 0 {
                    Button("Précédent", action: onPrevious)
                }
                Button(isLast ? "Terminer" : "Suivant", action: onNext)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(16)
        .frame(width: 400, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.accentColor.opacity(0.6), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Circuit découverte, étape \(step.id + 1) sur \(count)")
    }
}
