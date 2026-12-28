//
//  Notifier.swift
//  PRISM
//
//  Les notifications du Mac et la pastille du Dock. Les alertes sont calculées
//  quand PRISM s'ouvre ou revient au premier plan ; chacune n'est envoyée
//  qu'une fois. Rien ne part si l'on n'a pas activé les alertes.
//

import AppKit
import Foundation
import UserNotifications

enum Notifier {
    /// Les alertes sont-elles activées ? Non par défaut : macOS demande alors l'autorisation.
    static let enabledKey = "prism.alerts.on"
    /// La pastille du Dock pour les opérations reçues de l'iPhone. Oui par défaut.
    static let badgeKey = "prism.alerts.badge"
    private static let sentKey = "prism.alerts.sent"
    /// Au-delà, les alertes du jour sont regroupées en une seule notification.
    private static let burst = 4

    static func kindKey(_ kind: AlertItem.Kind) -> String { "prism.alerts." + kind.rawValue }

    /// Les familles d'alertes retenues dans les Réglages ; toutes tant que rien n'a été décoché.
    static var kinds: Set<AlertItem.Kind> {
        let defaults = UserDefaults.standard
        return Set(AlertItem.Kind.allCases.filter { defaults.object(forKey: kindKey($0)) == nil || defaults.bool(forKey: kindKey($0)) })
    }

    /// Demande à macOS le droit d'afficher des notifications. Rend vrai s'il est accordé.
    static func requestPermission() async -> Bool {
        let granted: Bool? = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        return granted ?? false
    }

    /// Envoie les alertes du jour qui ne l'ont pas encore été. `discreet` : sans aucun montant.
    static func deliver(ledger: Ledger, discreet: Bool) {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: enabledKey) else { return }
        let sent: [String] = defaults.stringArray(forKey: sentKey) ?? []
        let items: [AlertItem] = AlertPlan.items(ledger: ledger, kinds: kinds)
        let fresh: [AlertItem] = AlertPlan.fresh(items, sent: sent)
        guard !fresh.isEmpty else { return }
        UNUserNotificationCenter.current().delegate = AlertDelegate.shared
        if fresh.count > burst {
            let titles: String = fresh.prefix(3).map { $0.title }.joined(separator: " · ")
            post(id: "prism.summary." + (fresh.first?.id ?? ""), title: "\(fresh.count) alertes PRISM",
                 body: titles + "…", section: fresh.first?.section ?? "overview")
        } else {
            for item in fresh {
                post(id: item.id, title: item.title, body: discreet ? item.discreet : item.body, section: item.section)
            }
        }
        defaults.set(AlertPlan.remember(fresh, in: sent), forKey: sentKey)
    }

    private static func post(id: String, title: String, body: String, section: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = ["section": section]
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// Oublie ce qui a été envoyé : les alertes encore valables repartiront.
    static func forgetSent() {
        UserDefaults.standard.removeObject(forKey: sentKey)
    }

    /// La pastille du Dock : le nombre d'opérations reçues de l'iPhone, ou rien.
    static func setBadge(_ count: Int) {
        let defaults = UserDefaults.standard
        let isOn: Bool = defaults.object(forKey: badgeKey) == nil || defaults.bool(forKey: badgeKey)
        NSApplication.shared.dockTile.badgeLabel = (isOn && count > 0) ? String(count) : nil
    }
}

extension Notification.Name {
    /// Une notification cliquée demande l'ouverture d'une rubrique (l'objet porte sa valeur brute).
    nonisolated static let prismOpenSection = Notification.Name("prism.openSection")
}

/// Montre les notifications même quand PRISM est au premier plan, et ouvre la rubrique de celle que l'on clique.
nonisolated final class AlertDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AlertDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let section: String = response.notification.request.content.userInfo["section"] as? String ?? ""
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .prismOpenSection, object: section)
        }
        completionHandler()
    }
}
