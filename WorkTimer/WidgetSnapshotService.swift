import Foundation
import WidgetKit

/// Publie un instantané des stats vers le widget via l'App Group.
///
/// L'identifiant de l'App Group et les clés sont dans SharedKeys.swift,
/// compilé dans l'app et le widget. Si l'App Group est indisponible,
/// `UserDefaults(suiteName:)` retourne nil et ce service ne fait rien.
enum WidgetSnapshotService {

    private typealias Keys = SharedKeys.Snapshot

    /// Écrit l'instantané partagé et demande le rafraîchissement des timelines.
    /// Appelé depuis SiriSummaryCacheService.refresh — le point de passage
    /// unique après chaque mutation de données.
    static func write(_ snapshot: SiriSummarySnapshot) {
        guard let defaults = UserDefaults(suiteName: SharedKeys.appGroupID) else { return }

        defaults.set(snapshot.weeklyHours, forKey: Keys.weeklyHours)
        defaults.set(snapshot.overtimeSeconds, forKey: Keys.overtimeSeconds)
        defaults.set(snapshot.vacationBalance, forKey: Keys.vacationBalance)
        // Date du calcul, comme pour la montre : le widget juge la fraîcheur sur les données.
        defaults.set((snapshot.computedAt ?? Date()).timeIntervalSince1970, forKey: Keys.updatedAt)
        defaults.set(UserSettings.shared.useDecimalHours, forKey: Keys.useDecimalHours)

        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Met à jour le seul format des heures (réglage modifié) sans toucher aux chiffres.
    static func writeHourFormat(useDecimalHours: Bool) {
        guard let defaults = UserDefaults(suiteName: SharedKeys.appGroupID) else { return }
        defaults.set(useDecimalHours, forKey: Keys.useDecimalHours)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
