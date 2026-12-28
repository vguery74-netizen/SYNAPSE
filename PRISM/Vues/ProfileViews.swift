//
//  ProfileViews.swift
//  PRISM
//
//  L'écran d'ouverture : un code à douze chiffres, puis les vignettes des profils
//  (toutes pour un administrateur, la sienne seulement pour les autres).
//  L'écran simplifié d'un enfant, et la gestion des profils dans les Réglages.
//

import Foundation
import LocalAuthentication
import SwiftUI

/// Confirmation par Touch ID ou par le mot de passe de la session du Mac : le secours quand un code est oublié.
nonisolated enum MacAuth {
    static func confirm(_ reason: String) async -> Bool {
        let context = LAContext()
        var failure: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &failure) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

// MARK: - Vignette

struct ProfileTile: View {
    var profile: Profile
    var size: CGFloat = 132
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Appearance.color(profile.color).gradient)
                    .frame(width: size, height: size)
                    .overlay {
                        Text(profile.initial)
                            .font(.system(size: size * 0.46, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(Color.white.opacity(isHovered ? 0.95 : 0), lineWidth: 3)
                    }
                    .scaleEffect(isHovered ? 1.05 : 1)
                Text(profile.name)
                    .font(.title3)
                    .foregroundStyle(Color.white.opacity(isHovered ? 1 : 0.72))
                Text(profile.role.title)
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.45))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .accessibilityLabel("Profil " + profile.name + ", " + profile.role.title)
    }
}

// MARK: - Écran d'ouverture

struct ProfileGate: View {
    var store: DataStore
    @State private var code = ""
    /// Le profil que le code a désigné : ses vignettes sont alors montrées.
    @State private var opened: Profile?
    @State private var message = ""
    @State private var failures = 0
    @State private var blockedUntil: Date?
    @FocusState private var isTyping: Bool

    /// Les vignettes offertes : toutes pour un administrateur, la sienne pour les autres.
    private var tiles: [Profile] {
        guard let opened else { return [] }
        return opened.role == .admin ? store.profiles : [opened]
    }

    var body: some View {
        ZStack {
            Color(red: 0.07, green: 0.07, blue: 0.09).ignoresSafeArea()
            VStack(spacing: 34) {
                Text("PRISM")
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .kerning(6)
                    .foregroundStyle(Color.white.opacity(0.55))
                if opened == nil {
                    codeStep
                } else {
                    tileStep
                }
            }
            .padding(40)
        }
        .frame(minWidth: 720, minHeight: 520)
        .preferredColorScheme(.dark)
        .onAppear { isTyping = true }
    }

    private var codeStep: some View {
        VStack(spacing: 22) {
            Text("Qui est-ce ?")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.white)
            Text("Entrez votre code à douze chiffres.")
                .foregroundStyle(Color.white.opacity(0.6))
            HStack(spacing: 10) {
                ForEach(0..<Profile.codeLength, id: \.self) { index in
                    Circle()
                        .fill(index < code.count ? Color.white : Color.white.opacity(0.18))
                        .frame(width: 13, height: 13)
                        .padding(.trailing, index % 4 == 3 && index < Profile.codeLength - 1 ? 10 : 0)
                }
            }
            .accessibilityLabel("\(code.count) chiffres saisis sur douze")
            SecureField("Code", text: $code)
                .textFieldStyle(.plain)
                .focused($isTyping)
                .multilineTextAlignment(.center)
                .frame(width: 220)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(.white)
                .onChange(of: code) { _, typed in check(typed) }
                .onSubmit { check(code) }
            Text(message.isEmpty ? " " : message)
                .font(.callout)
                .foregroundStyle(.orange)
            Button("Code oublié ? Ouvrir avec Touch ID ou le mot de passe du Mac") { recover() }
                .buttonStyle(.plain)
                .font(.callout)
                .foregroundStyle(Color.white.opacity(0.5))
        }
    }

    private var tileStep: some View {
        VStack(spacing: 30) {
            Text(tiles.count > 1 ? "Qui regarde les comptes ?" : "Bonjour")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.white)
            HStack(alignment: .top, spacing: 30) {
                ForEach(tiles) { profile in
                    ProfileTile(profile: profile) { store.enter(profile) }
                }
            }
            Button("Changer de code") {
                opened = nil
                code = ""
                isTyping = true
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.white.opacity(0.5))
        }
    }

    /// Garde les chiffres, douze au plus, et vérifie le code dès qu'il est complet.
    private func check(_ typed: String) {
        let digits: String = String(typed.filter { $0 >= "0" && $0 <= "9" }.prefix(Profile.codeLength))
        if digits != typed {
            code = digits
            return
        }
        guard digits.count == Profile.codeLength else { return }
        if let until = blockedUntil, until > Date() {
            message = "Trop d'essais. Réessayez dans " + String(max(1, Int(until.timeIntervalSinceNow.rounded(.up)))) + " s."
            code = ""
            return
        }
        if let profile = store.profile(forCode: digits) {
            failures = 0
            message = ""
            opened = profile
        } else {
            failures += 1
            message = "Ce code ne correspond à aucun profil."
            // Cinq erreurs de suite : trente secondes d'attente, puis une minute, deux...
            if failures >= 5 { blockedUntil = Date().addingTimeInterval(30 * Double(1 << min(failures - 5, 4))) }
        }
        code = ""
    }

    /// Secours : la session du Mac ouvre les vignettes comme un administrateur, le temps de choisir un nouveau code.
    private func recover() {
        guard let admin = store.profiles.first(where: { $0.role == .admin }) else { return }
        Task {
            let confirmed: Bool = await MacAuth.confirm("ouvrir PRISM sans le code")
            if confirmed {
                message = ""
                opened = admin
            } else {
                message = "La session du Mac n'a pas confirmé."
            }
        }
    }
}

// MARK: - Écran d'un enfant

struct ChildHomeView: View {
    var store: DataStore
    var ledger: Ledger
    var profile: Profile

    var body: some View {
        let accounts: [Account] = ledger.accounts
        let total: Double = accounts.reduce(0) { $0 + ledger.balance(of: $1) }
        let recent: [Flow] = Array(ledger.flows.filter { $0.date <= ledger.today }.prefix(15))
        let period: Period = ledger.periods.current
        let summary: PeriodSummary = ledger.summary(of: period)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 16) {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Appearance.color(profile.color).gradient)
                        .frame(width: 56, height: 56)
                        .overlay { Text(profile.initial).font(.title.bold()).foregroundStyle(.white) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Bonjour " + profile.name).font(.largeTitle.bold())
                        Text("Voici ton argent.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Changer de profil") { store.leave() }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tu as en tout").foregroundStyle(.secondary)
                    Text(Formats.euros(total))
                        .font(.system(size: 54, weight: .bold, design: .rounded))
                        .foregroundStyle(Appearance.color(profile.color))
                }
                HStack(spacing: 14) {
                    KeyFigure(title: "Reçu ce mois-ci", value: Formats.euros(summary.income), note: period.label, color: .green)
                    KeyFigure(title: "Dépensé ce mois-ci", value: Formats.euros(summary.expenses), note: period.label)
                }
                Card(title: accounts.count > 1 ? "Tes comptes" : "Ton compte") { EmptyView() } content: {
                    if accounts.isEmpty {
                        Text("Aucun compte ne t'est encore attribué. Demande à un parent de le faire dans les Réglages.")
                            .foregroundStyle(.secondary)
                    }
                    VStack(spacing: 0) {
                        ForEach(accounts) { account in
                            if account.id != accounts.first?.id { Divider() }
                            HStack {
                                Label(account.name, systemImage: "banknote")
                                Spacer()
                                Text(Formats.euros(ledger.balance(of: account))).fontWeight(.semibold).monospacedDigit()
                            }
                            .padding(.vertical, 8)
                        }
                    }
                }
                Card(title: "Les derniers mouvements") { EmptyView() } content: {
                    if recent.isEmpty {
                        Text("Rien pour l'instant.").foregroundStyle(.secondary)
                    }
                    VStack(spacing: 0) {
                        ForEach(recent) { flow in
                            if flow.id != recent.first?.id { Divider() }
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(flow.label ?? flow.category ?? "Mouvement")
                                    Text(Formats.day(flow.date)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(Formats.signedEuros(flow.signedAmount))
                                    .monospacedDigit()
                                    .foregroundStyle(flow.isIncome ? Color.green : Color.primary)
                            }
                            .padding(.vertical, 7)
                        }
                    }
                }
            }
            .padding(30)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .modifier(CanvasBackground())
        .frame(minWidth: 620, minHeight: 480)
    }
}

// MARK: - Réglages › Profils

struct ProfileRequest: Identifiable {
    var profile: Profile
    var isNew: Bool
    var id: String { profile.id }
}

struct ProfilesPane: View {
    var store: DataStore
    @State private var request: ProfileRequest?

    var body: some View {
        let profiles: [Profile] = store.profiles
        Card(title: "Profils") {
            Button(profiles.isEmpty ? "Créer le premier profil" : "Ajouter un profil") {
                let color: String = Profile.colors[profiles.count % Profile.colors.count]
                request = ProfileRequest(profile: Profile(id: "pr-" + UUID().uuidString.prefix(8).lowercased(), name: "",
                                                          role: profiles.isEmpty ? .admin : .adult, color: color), isNew: true)
            }
            .controlSize(.small)
        } content: {
            if profiles.isEmpty {
                Text("Sans profil, PRISM s'ouvre directement, comme aujourd'hui. Dès qu'un profil existe, l'ouverture demande un code à douze chiffres : un administrateur voit alors toutes les vignettes, les autres seulement la leur.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                ForEach(profiles) { profile in
                    if profile.id != profiles.first?.id { Divider() }
                    SettingRow(title: profile.name, detail: detail(profile)) {
                        Pill(text: profile.role.title, tone: profile.role == .admin ? .accent : .neutral)
                        Button("Modifier") { request = ProfileRequest(profile: profile, isNew: false) }
                    }
                }
            }
            Text("Un adulte voit ses comptes et les comptes communs (ceux qui n'appartiennent à personne). Un enfant ne voit que ses comptes, sur un écran simplifié, sans pouvoir rien modifier. Seul un administrateur ouvre les Réglages, les Données, le Patrimoine, les Prêts, la Paie et l'impôt, la Répartition et l'Emploi à domicile.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Le code protège l'affichage dans l'app. Il ne chiffre pas le fichier de données : quiconque ouvre la session du Mac peut lire ce fichier. Pour une vraie séparation, donnez à chacun sa propre session macOS et gardez la vôtre verrouillée.")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        .sheet(item: $request) { item in
            ProfileEditor(store: store, profile: item.profile, isNew: item.isNew)
        }
    }

    private func detail(_ profile: Profile) -> String {
        let names: [String] = profile.accountIDs.compactMap { id in store.database?.accounts.first { $0.id == id }?.name }
        if profile.role == .admin { return names.isEmpty ? "tous les comptes" : "tous les comptes · titulaire de " + names.joined(separator: ", ") }
        return names.isEmpty ? "aucun compte personnel" : names.joined(separator: ", ")
    }
}

struct ProfileEditor: View {
    var store: DataStore
    @State var profile: Profile
    var isNew: Bool
    @State private var code = ""
    @State private var confirmation = ""
    @State private var problem = ""
    @State private var isDeleting = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let accounts: [Account] = store.database?.accounts ?? []
        let owners: [String: Profile] = store.database?.accountOwners ?? [:]
        NavigationStack {
            Form {
                Section {
                    TextField("Prénom", text: $profile.name)
                    Picker("Rôle", selection: $profile.role) {
                        ForEach(Profile.Role.allCases, id: \.self) { role in
                            Text(role.title + " : " + role.detail).tag(role)
                        }
                    }
                    Picker("Couleur", selection: $profile.color) {
                        ForEach(Profile.colors, id: \.self) { key in
                            Text(Appearance.accents.first { $0.key == key }?.name ?? key).tag(key)
                        }
                    }
                }
                Section {
                    ForEach(accounts) { account in
                        Toggle(isOn: ownership(account.id)) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(account.name)
                                Text(ownerNote(account.id, owners)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Ses comptes personnels")
                } footer: {
                    Text("Un compte coché ici n'est plus visible des autres adultes. Un compte que personne ne coche reste commun.")
                }
                Section {
                    SecureField(isNew ? "Code à douze chiffres" : "Nouveau code (laisser vide pour garder l'actuel)", text: $code)
                    SecureField("Le même code, une seconde fois", text: $confirmation)
                } header: {
                    Text("Code")
                } footer: {
                    Text(problem.isEmpty ? "Douze chiffres, différents pour chaque profil. PRISM n'en garde qu'une empreinte : il ne peut pas vous le rappeler." : problem)
                        .foregroundStyle(problem.isEmpty ? Color.secondary : Color.orange)
                }
                if !isNew {
                    Section {
                        Button("Supprimer ce profil", role: .destructive) { isDeleting = true }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "Nouveau profil" : profile.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() } }
            }
            .confirmationDialog("Supprimer le profil " + profile.name + " ?", isPresented: $isDeleting) {
                Button("Supprimer", role: .destructive) { remove() }
            } message: {
                Text("Ses comptes redeviennent communs. Aucune opération n'est supprimée.")
            }
        }
        .frame(minWidth: 480, minHeight: 560)
    }

    private func ownership(_ accountID: String) -> Binding<Bool> {
        Binding(get: { profile.accountIDs.contains(accountID) }, set: { isOn in
            profile.accountIDs.removeAll { $0 == accountID }
            if isOn { profile.accountIDs.append(accountID) }
        })
    }

    private func ownerNote(_ accountID: String, _ owners: [String: Profile]) -> String {
        guard let owner = owners[accountID] else { return "commun" }
        return owner.id == profile.id ? "à ce profil" : "aujourd'hui à " + owner.name
    }

    private func save() {
        let typed: String = code.trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty || isNew {
            guard CodeHash.isValid(typed) else {
                problem = "Le code doit compter douze chiffres."
                return
            }
            guard typed == confirmation.trimmingCharacters(in: .whitespaces) else {
                problem = "Les deux saisies du code ne sont pas identiques."
                return
            }
        }
        let wasFirst: Bool = store.profiles.isEmpty
        let saved: Profile = profile
        let newCode: String? = typed.isEmpty ? nil : typed
        if store.update({ try $0.saveProfile(saved, code: newCode) }) {
            // Le premier profil créé est celui de la personne devant l'écran : elle y entre aussitôt.
            if wasFirst, let created = store.profiles.first(where: { $0.id == saved.id }) { store.enter(created) }
            dismiss()
        } else {
            problem = store.errorMessage ?? "Ce profil n'a pas pu être enregistré."
        }
    }

    private func remove() {
        let id: String = profile.id
        if store.update({ try $0.deleteProfile(id: id) }) {
            dismiss()
        } else {
            problem = store.errorMessage ?? "Ce profil n'a pas pu être supprimé."
        }
    }
}
