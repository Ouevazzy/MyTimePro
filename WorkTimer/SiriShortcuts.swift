//
//  SiriShortcuts.swift
//  WorkTimer
//
//  Intégration des raccourcis Siri
//

import Foundation
import SwiftUI
import AppIntents

/// Accès Pro des intentions Siri payantes (partagé par les fichiers d'intentions).
enum SiriProAccess {
    @MainActor
    static func isAllowed() async -> Bool {
        await StoreManager.shared.refreshPurchaseStatus()
        return StoreManager.shared.isPro
    }

    static var requiredDialog: String {
        "siri.dialog.proRequired".localized
    }
}

// MARK: - Commandes Siri en attente

/// Commande déposée par une intention Siri (ou par le widget sans conteneur)
/// et exécutée par l'app au premier plan (`SiriShortcutsHelper.checkSiriActions`).
/// Chaque commande garde ses deux clés UserDefaults d'origine, inchangées :
/// un drapeau « en attente » et la valeur associée (heure, type, destination, date).
enum PendingSiriAction: CaseIterable {
    case startTimer
    case stopTimer
    case quickAdd
    case openDestination
    case openCalendarDate

    /// Drapeau « commande en attente ».
    var flagKey: String {
        switch self {
        case .startTimer: return "siri_should_start_timer"
        case .stopTimer: return "siri_should_stop_timer"
        case .quickAdd: return "siri_should_quick_add"
        case .openDestination: return "siri_should_open_destination"
        case .openCalendarDate: return "siri_should_open_calendar_date"
        }
    }

    /// Valeur associée à la commande.
    var valueKey: String {
        switch self {
        case .startTimer: return "siri_timer_start_time"
        case .stopTimer: return "siri_timer_stop_time"
        case .quickAdd: return "siri_quick_add_type"
        case .openDestination: return "siri_open_destination"
        case .openCalendarDate: return "siri_open_calendar_date"
        }
    }

    /// Dépose la commande avec sa valeur.
    func record(_ value: Any, in defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: valueKey)
        defaults.set(true, forKey: flagKey)
    }

    /// Retire le drapeau ; renvoie true si la commande était en attente.
    func consume(in defaults: UserDefaults = .standard) -> Bool {
        guard defaults.bool(forKey: flagKey) else { return false }
        defaults.removeObject(forKey: flagKey)
        return true
    }
}

// MARK: - Siri Helper

class SiriShortcutsHelper {
    static let shared = SiriShortcutsHelper()
    private static let appShortcutParametersRefreshKey = "siri_app_shortcuts_parameter_refresh_signature"
    private static let appShortcutParametersSchemaVersion = "2026-05-24.1"

    private init() {}

    @discardableResult
    func refreshAppShortcutParametersIfNeeded(
        signature: String = SiriShortcutsHelper.currentAppShortcutParametersSignature(),
        updateParameters: () -> Void = WorkTimerShortcuts.updateAppShortcutParameters
    ) -> Bool {
        guard UserDefaults.standard.string(forKey: Self.appShortcutParametersRefreshKey) != signature else {
            return false
        }

        updateParameters()
        UserDefaults.standard.set(signature, forKey: Self.appShortcutParametersRefreshKey)
        return true
    }
    
    /// Met à jour les données en cache pour Siri.
    /// - Parameter computedAt: moment pour lequel les valeurs ont été calculées ; sans
    ///   date connue, l'ancienne est retirée plutôt que de dater les nouvelles heures.
    func updateCachedData(overtimeSeconds: Int, vacationBalance: Double, weeklyHours: Double = 0, computedAt: Date? = nil) {
        UserDefaults.standard.set(overtimeSeconds, forKey: "cached_overtime_seconds")
        UserDefaults.standard.set(vacationBalance, forKey: "cached_vacation_balance")
        UserDefaults.standard.set(weeklyHours, forKey: "cached_weekly_hours")
        if let computedAt {
            UserDefaults.standard.set(computedAt.timeIntervalSince1970, forKey: "cached_summary_date")
        } else {
            UserDefaults.standard.removeObject(forKey: "cached_summary_date")
        }
    }

    func updateCachedData(_ snapshot: SiriSummarySnapshot) {
        updateCachedData(
            overtimeSeconds: snapshot.overtimeSeconds,
            vacationBalance: snapshot.vacationBalance,
            weeklyHours: snapshot.weeklyHours,
            computedAt: snapshot.computedAt
        )
    }

    /// Valeurs en cache, avec le moment de leur calcul (`nil` avant le premier) :
    /// les heures de la semaine ne valent que pour la semaine de ce calcul.
    func cachedSummarySnapshot() -> SiriSummarySnapshot {
        let interval = UserDefaults.standard.double(forKey: "cached_summary_date")
        return SiriSummarySnapshot(
            overtimeSeconds: UserDefaults.standard.integer(forKey: "cached_overtime_seconds"),
            vacationBalance: UserDefaults.standard.double(forKey: "cached_vacation_balance"),
            weeklyHours: UserDefaults.standard.double(forKey: "cached_weekly_hours"),
            computedAt: interval > 0 ? Date(timeIntervalSince1970: interval) : nil
        )
    }
    
    /// Retire et renvoie la prochaine commande Siri en attente, s'il y en a une.
    func checkSiriActions() -> SiriAction? {
        let defaults = UserDefaults.standard

        if PendingSiriAction.startTimer.consume(in: defaults) {
            let startTime = defaults.double(forKey: PendingSiriAction.startTimer.valueKey)
            return .startTimer(at: Date(timeIntervalSince1970: startTime))
        }

        if PendingSiriAction.stopTimer.consume(in: defaults) {
            let stopTime = defaults.double(forKey: PendingSiriAction.stopTimer.valueKey)
            return .stopTimer(at: Date(timeIntervalSince1970: stopTime))
        }

        if PendingSiriAction.quickAdd.consume(in: defaults) {
            let type = defaults.string(forKey: PendingSiriAction.quickAdd.valueKey) ?? WorkDayType.work.rawValue
            return .quickAdd(type: WorkDayType(rawValue: type) ?? .work)
        }

        if PendingSiriAction.openDestination.consume(in: defaults) {
            let rawDestination = defaults.string(forKey: PendingSiriAction.openDestination.valueKey) ?? WorkTimerDestinationIntentValue.calendar.rawValue
            return .openDestination(WorkTimerDestinationIntentValue(rawValue: rawDestination) ?? .calendar)
        }

        if PendingSiriAction.openCalendarDate.consume(in: defaults) {
            let timestamp = defaults.double(forKey: PendingSiriAction.openCalendarDate.valueKey)
            return .openCalendarDate(Date(timeIntervalSince1970: timestamp))
        }
        
        return nil
    }

    private static func currentAppShortcutParametersSignature() -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(version).\(build).\(appShortcutParametersSchemaVersion)"
    }
    
    enum SiriAction {
        case startTimer(at: Date)
        case stopTimer(at: Date)
        case createEntry(arrivalTime: Date)
        case updateEntry(departureTime: Date)
        case quickAdd(type: WorkDayType)
        case openDestination(WorkTimerDestinationIntentValue)
        case openCalendarDate(Date)
    }
}
