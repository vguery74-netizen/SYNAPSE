//
//  OnboardingView.swift
//  PRISM
//
//  Premier démarrage, en quatre étapes : choisir comment commencer, vérifier ses
//  données, régler l'essentiel, puis découvrir l'application. Rien n'est
//  enregistré avant la fin de la troisième étape.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct OnboardingView: View {
    var store: DataStore
    /// Appelé à la fin ; vrai si le circuit découverte est demandé.
    var onFinish: (Bool) -> Void

    private enum Way { case imported, fresh }

    @State private var step = 0
    @State private var way: Way = .imported
    @State private var pending: Database?
    @State private var fileName = ""
    @State private var isPickingFile = false
    @State private var accountName = "Compte courant"
    @State private var bankName = ""
    @State private var balance = ""
    @State private var mode: PeriodConfig.Mode = .calendar
    @State private var anchorDay = 25
    @State private var problem: String?

    private static let names = ["Bienvenue", "Vos données", "L'essentiel", "C'est prêt"]

    // MARK: Cadre

    private var header: some View {
        HStack(spacing: 24) {
            Text("PRISM")
                .font(.headline)
                .tracking(1)
            ForEach(Array(OnboardingView.names.enumerated()), id: \.offset) { index, name in
                HStack(spacing: 7) {
                    ZStack {
                        Circle().fill(index == step ? Color.accentColor : (index < step ? Color.green.opacity(0.2) : Color.primary.opacity(0.08)))
                        if index < step {
                            Image(systemName: "checkmark").font(.caption2.weight(.bold)).foregroundStyle(.green)
                        } else {
                            Text(String(index + 1)).font(.caption.weight(.semibold)).foregroundStyle(index == step ? Color.white : Color.secondary)
                        }
                    }
                    .frame(width: 22, height: 22)
                    Text(name)
                        .font(.callout)
                        .fontWeight(index == step ? .semibold : .regular)
                        .foregroundStyle(index == step ? Color.accentColor : Color.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Étape \(index + 1) : " + name + (index < step ? ", faite" : (index == step ? ", en cours" : "")))
            }
            Spacer()
        }
        .padding(.horizontal, 28)
        .frame(height: 56)
        .background(.background)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Label("Vos données restent sur ce Mac.", systemImage: "lock")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if step > 0 && step < 3 {
                Button("Retour") { problem = nil; step -= 1 }
            }
            if step == 3 {
                Button("Aller à l'Accueil") { onFinish(false) }
                Button("Faire le tour") { onFinish(true) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(step == 2 ? (way == .imported ? "Reprendre ces données" : "Créer mon espace") : "Continuer") { advance() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(step == 1 && way == .imported && pending == nil)
            }
        }
        .padding(.horizontal, 28)
        .frame(height: 64)
        .background(.background)
    }

    private func title(_ text: String, _ lead: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).font(.largeTitle.weight(.bold))
            Text(lead)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 640, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Étapes

    private func wayCard(_ target: Way, symbol: String, title: String, text: String, tag: String) -> some View {
        let isOn: Bool = way == target
        return Button {
            way = target
            pending = nil
            problem = nil
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(title).font(.headline)
                Text(text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(tag)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(isOn ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.06), in: Capsule())
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
            .background(isOn ? Color.accentColor.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 14))
            .background(.background, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(isOn ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: isOn ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 20) {
            title("Vos comptes, clairs en un coup d'œil",
                  "PRISM suit vos dépenses, votre budget et votre patrimoine, sans rien envoyer en ligne. Deux façons de commencer.")
            HStack(alignment: .top, spacing: 16) {
                wayCard(.imported, symbol: "tray.and.arrow.down", title: "Reprendre mes données de Balance",
                        text: "Vous choisissez le fichier d'export de Balance. Comptes, opérations, budget, charges fixes et prêts sont repris tels quels.",
                        tag: "si vous veniez de Balance")
                wayCard(.fresh, symbol: "plus.circle", title: "Partir de zéro",
                        text: "Vous créez un premier compte et saisissez son solde. Le reste se remplit au fil de l'eau, ou par l'import d'un relevé bancaire.",
                        tag: "5 minutes")
            }
            Text("Vous pourrez changer d'avis : l'écran Données permet de repartir d'un fichier à tout moment.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func found(_ count: Int, _ text: String, _ status: String, isFine: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isFine ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(isFine ? Color.green : Color.orange)
                .accessibilityHidden(true)
            Text(String(count)).fontWeight(.semibold).monospacedDigit()
            Text(text)
            Spacer(minLength: 8)
            Text(status)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isFine ? Color.green : Color.orange)
        }
        .padding(.vertical, 6)
    }

    private func rangeText(_ summary: ImportSummary) -> String {
        guard let first = summary.firstDate, let last = summary.lastDate else { return "opérations" }
        return "opérations, du " + Formats.day(first) + " au " + Formats.day(last)
    }

    @ViewBuilder
    private var importStep: some View {
        title(pending == nil ? "Choisissez votre fichier" : "Votre fichier a été lu",
              pending == nil ? "Dans Balance, ouvrez Réglages puis « Export complet » et téléchargez le fichier. L'original n'est pas modifié."
                             : "Rien n'est encore enregistré. Vérifiez ce que PRISM a trouvé, puis continuez.")
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 10) {
                Image(systemName: "doc.text")
                    .font(.largeTitle)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(fileName.isEmpty ? "Aucun fichier choisi" : fileName)
                    .fontWeight(.semibold)
                    .multilineTextAlignment(.center)
                Button(fileName.isEmpty ? "Choisir le fichier d'export…" : "Choisir un autre fichier…") { isPickingFile = true }
            }
            .padding(22)
            .frame(width: 300)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            if let pending {
                let summary = ImportSummary(database: pending)
                VStack(alignment: .leading, spacing: 0) {
                    found(summary.accounts, summary.banks > 0 ? "comptes dans \(summary.banks) banques" : "comptes", "repris", isFine: summary.accounts > 0)
                    Divider()
                    found(summary.flows, rangeText(summary), "reprises", isFine: true)
                    Divider()
                    found(summary.recurrences, "charges fixes", "reprises", isFine: true)
                    if summary.loans > 0 {
                        Divider()
                        found(summary.loans, "prêts, à regrouper dans un bien", "à compléter", isFine: false)
                    }
                    if summary.uncategorized > 0 {
                        Divider()
                        found(summary.uncategorized, "opérations sans catégorie", "à classer plus tard", isFine: false)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.background, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.1), lineWidth: 1))
            }
        }
    }

    @ViewBuilder
    private var freshStep: some View {
        title("Votre premier compte", "Un seul suffit pour commencer : celui de vos dépenses courantes. Vous ajouterez les autres dans Comptes.")
        Form {
            TextField("Nom du compte", text: $accountName, prompt: Text("ex. Compte courant"))
            TextField("Banque", text: $bankName, prompt: Text("Facultatif"))
            TextField("Solde actuel (€)", text: $balance, prompt: Text("0,00"))
        }
        .formStyle(.grouped)
        .frame(maxWidth: 520)
        .scrollDisabled(true)
    }

    private func modeCard(_ target: PeriodConfig.Mode, _ title: String, _ text: String) -> some View {
        let isOn: Bool = mode == target
        return Button {
            mode = target
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.semibold).foregroundStyle(isOn ? Color.accentColor : Color.primary)
                Text(text).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isOn ? Color.accentColor.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .background(.background, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(isOn ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: isOn ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder
    private var essentials: some View {
        title("Un réglage, et c'est tout", "Il décide de ce que l'Accueil et le Budget vous montrent. Il se change ensuite dans Réglages.")
        VStack(alignment: .leading, spacing: 8) {
            Text("Vos périodes de budget").fontWeight(.semibold)
            HStack(alignment: .top, spacing: 10) {
                modeCard(.calendar, "Mois civil", "du 1er au dernier jour")
                modeCard(.fixed, "Jour fixe", "du \(anchorDay) au \(anchorDay == 1 ? 31 : anchorDay - 1), par exemple")
                modeCard(.payMonth, "Salaire calendaire", "chaque paie ouvre le mois qu'elle finance")
            }
            if mode == .fixed {
                Stepper("La période commence le \(anchorDay) du mois", value: $anchorDay, in: 1...31)
                    .frame(maxWidth: 320)
            }
            if mode == .payMonth {
                Text("PRISM reconnaît le salaire à sa sous-catégorie « Salaire », ou à un libellé qui contient ce mot. À chaque paie, il propose le mois qu'elle finance : vous confirmez ou corrigez.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        Label("Pour masquer les montants à l'écran, l'œil se trouve en haut de la barre latérale.", systemImage: "eye.slash")
            .font(.callout)
            .foregroundStyle(.secondary)
    }

    private func todo(_ text: String, _ detail: String, isDone: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isDone ? "checkmark.circle.fill" : "arrow.right.circle")
                .foregroundStyle(isDone ? Color.green : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(text)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(isDone ? "fait" : "quand vous voulez")
                .font(.caption.weight(.semibold))
                .foregroundStyle(isDone ? Color.green : Color.secondary)
        }
        .padding(.vertical, 7)
    }

    @ViewBuilder
    private var ready: some View {
        let summary: ImportSummary? = store.database.map { ImportSummary(database: $0) }
        title("PRISM est prêt", "Vos comptes sont en place. Deux minutes suffisent pour voir où tout se trouve.")
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 0) {
                todo(way == .imported ? "Données reprises" : "Premier compte créé",
                     "\(summary?.accounts ?? 0) comptes, \(summary?.flows ?? 0) opérations", isDone: true)
                Divider()
                todo("Périodes réglées", PeriodConfig(mode: mode, anchorDay: anchorDay).summary, isDone: true)
                if let summary, summary.loans > 0 {
                    Divider()
                    todo("Regrouper vos prêts dans un bien", "rubrique Prêts : pour régler la part de chacun", isDone: false)
                }
                if let summary, summary.uncategorized > 0 {
                    Divider()
                    todo("Classer \(summary.uncategorized) opérations", "Opérations, filtre « Sans catégorie »", isDone: false)
                }
                if way == .fresh {
                    Divider()
                    todo("Ajouter vos autres comptes", "rubrique Comptes", isDone: false)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.background, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.1), lineWidth: 1))
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "play.circle").font(.title2).foregroundStyle(.tint).accessibilityHidden(true)
                Text("Le circuit découverte").font(.headline)
                Text("\(Tour.steps.count) étapes, 2 minutes : l'Accueil, la saisie, le Budget, les charges fixes, le patrimoine. Vous pourrez le relancer depuis l'Aide.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            .frame(width: 300, alignment: .leading)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.accentColor.opacity(0.5), lineWidth: 1))
        }
    }

    // MARK: Avancer

    private func advance() {
        problem = nil
        switch step {
        case 0:
            step = 1
        case 1:
            if way == .fresh {
                let name = accountName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else {
                    problem = "Donnez un nom au compte."
                    return
                }
                let trimmed = balance.trimmingCharacters(in: .whitespaces)
                guard let amount = trimmed.isEmpty ? 0 : Formats.amount(from: trimmed) else {
                    problem = "Le solde n'est pas reconnu."
                    return
                }
                var database = Database.empty(today: Formats.todayISO())
                database.addFirstAccount(name: name, bank: bankName, balance: amount)
                pending = database
            } else if let pending {
                mode = pending.periodConfig.mode
                anchorDay = pending.periodConfig.anchorDay
            }
            if pending != nil { step = 2 }
        case 2:
            guard var database = pending else { return }
            database.setPeriodConfig(PeriodConfig(mode: mode, anchorDay: mode == .calendar ? 1 : anchorDay))
            if store.adopt(database) {
                step = 3
            } else {
                problem = store.errorMessage ?? "Enregistrement impossible."
            }
        default:
            break
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    switch step {
                    case 0: welcome
                    case 1:
                        if way == .imported { importStep } else { freshStep }
                    case 2: essentials
                    default: ready
                    }
                    if let message = problem ?? (step == 1 ? store.errorMessage : nil) {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 56)
                .padding(.vertical, 34)
                .frame(maxWidth: 960, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            Divider()
            footer
        }
        .modifier(CanvasBackground())
        .frame(minWidth: 860, minHeight: 600)
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                fileName = url.lastPathComponent
                pending = store.readExport(from: url)
            case .failure(let error):
                problem = error.localizedDescription
            }
        }
    }
}
