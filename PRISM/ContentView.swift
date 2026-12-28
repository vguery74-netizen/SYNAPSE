//
//  ContentView.swift
//  PRISM
//
//  Point d'entrée de l'interface : l'écran d'import tant qu'il n'y a pas de
//  données, la fenêtre principale ensuite.
//

import Foundation
import SwiftUI

struct ContentView: View {
    @State private var store = DataStore()
    @AppStorage(Appearance.schemeKey) private var scheme = "system"
    @AppStorage(Appearance.accentKey) private var accent = "blue"
    @AppStorage(Appearance.hideKey) private var hidesAmounts = false
    /// Vrai tant que le premier démarrage n'est pas terminé, même une fois les données en place.
    @State private var isOnboarding = false
    /// Le circuit découverte a été demandé à la fin du premier démarrage.
    @State private var startsTour = false

    var body: some View {
        // Le masquage vaut pour tous les montants : il est posé avant de construire les écrans.
        let _ = (Formats.hidesAmounts = hidesAmounts)
        Group {
            if let ledger = store.ledger, !isOnboarding {
                if store.needsProfile {
                    // Des profils existent et personne n'est entré : le code, puis les vignettes.
                    ProfileGate(store: store)
                } else if let profile = store.session, profile.role == .child {
                    ChildHomeView(store: store, ledger: ledger, profile: profile)
                } else {
                    MainView(store: store, ledger: ledger, startsTour: $startsTour)
                        .id(store.session?.id ?? "foyer")
                }
            } else {
                OnboardingView(store: store) { wantsTour in
                    startsTour = wantsTour
                    isOnboarding = false
                }
                .onAppear { isOnboarding = true }
            }
        }
        .id(hidesAmounts)
        .tint(Appearance.color(accent))
        .preferredColorScheme(Appearance.scheme(scheme))
    }
}

#Preview {
    ContentView()
}
