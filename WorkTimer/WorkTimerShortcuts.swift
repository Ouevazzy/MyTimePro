//
//  WorkTimerShortcuts.swift
//  WorkTimer
//
//  Raccourcis d'app proposés à Siri et à l'app Raccourcis.
//

import AppIntents

// MARK: - App Shortcuts Provider

struct WorkTimerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogArrivalIntent(),
            phrases: [
                "Pointer mon arrivée avec \(.applicationName)",
                "Je commence le travail avec \(.applicationName)",
                "Démarrer ma journée avec \(.applicationName)"
            ],
            shortTitle: "siri.shortcut.arrival.title",
            systemImageName: "clock.badge.checkmark"
        )
        
        AppShortcut(
            intent: LogDepartureIntent(),
            phrases: [
                "Pointer mon départ avec \(.applicationName)",
                "Je finis le travail avec \(.applicationName)",
                "Terminer ma journée avec \(.applicationName)"
            ],
            shortTitle: "siri.shortcut.departure.title",
            systemImageName: "clock.badge.xmark"
        )
        
        AppShortcut(
            intent: GetOvertimeIntent(),
            phrases: [
                "Mes heures supplémentaires avec \(.applicationName)",
                "Combien d'heures sup avec \(.applicationName)",
                "Mon solde d'heures avec \(.applicationName)"
            ],
            shortTitle: "siri.shortcut.overtime.title",
            systemImageName: "clock.arrow.circlepath"
        )
        
        AppShortcut(
            intent: GetVacationBalanceIntent(),
            phrases: [
                "Mes jours de congés avec \(.applicationName)",
                "Combien de congés il me reste avec \(.applicationName)",
                "Mon solde de vacances avec \(.applicationName)"
            ],
            shortTitle: "siri.shortcut.vacation.title",
            systemImageName: "sun.max.fill"
        )

        AppShortcut(
            intent: GetWeeklySummaryIntent(),
            phrases: [
                "Mon résumé de la semaine avec \(.applicationName)",
                "Ma semaine de travail avec \(.applicationName)",
                "Récap de ma semaine avec \(.applicationName)"
            ],
            shortTitle: "siri.shortcut.weeklySummary.title",
            systemImageName: "chart.bar.doc.horizontal"
        )

        AppShortcut(
            intent: QuickAddWorkDayIntent(),
            phrases: [
                "Ajouter une journée avec \(.applicationName)",
                "Créer une entrée avec \(.applicationName)",
                "Nouvelle journée avec \(.applicationName)"
            ],
            shortTitle: "siri.shortcut.quickAdd.title",
            systemImageName: "calendar.badge.plus"
        )

        AppShortcut(
            intent: OpenWorkTimerDestinationIntent(),
            phrases: [
                "Ouvrir \(\.$destination) dans \(.applicationName)",
                "Afficher \(\.$destination) avec \(.applicationName)",
                "Aller à \(\.$destination) dans \(.applicationName)"
            ],
            shortTitle: "siri.shortcut.openDestination.title",
            systemImageName: "arrow.forward.circle"
        )

        AppShortcut(
            intent: OpenCalendarDateIntent(),
            phrases: [
                "Ouvrir une date dans \(.applicationName)",
                "Afficher une journée avec \(.applicationName)",
                "Voir le calendrier à une date avec \(.applicationName)"
            ],
            shortTitle: "siri.shortcut.openDate.title",
            systemImageName: "calendar.badge.clock"
        )

        AppShortcut(
            intent: OpenCalendarPresetIntent(),
            phrases: [
                "Ouvrir \(\.$preset) dans \(.applicationName)",
                "Afficher \(\.$preset) avec \(.applicationName)",
                "Voir \(\.$preset) dans \(.applicationName)"
            ],
            shortTitle: "siri.shortcut.openPresetDate.title",
            systemImageName: "calendar.circle"
        )
    }
}
