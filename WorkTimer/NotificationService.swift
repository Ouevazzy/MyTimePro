//
//  NotificationService.swift
//  WorkTimer
//
//  Service de gestion des notifications de rappel
//

import Foundation
import UserNotifications
import SwiftUI
import SwiftData

@MainActor
@Observable
class NotificationService {
    // MARK: - Singleton
    static let shared = NotificationService()
    
    // MARK: - Properties
    private(set) var isAuthorized = false
    private(set) var pendingNotifications: [UNNotificationRequest] = []
    private static let testNotificationDelay: TimeInterval = 5
    /// Replanification en cours : les demandes sont traitées l'une après l'autre.
    @ObservationIgnored private var reminderTask: Task<Void, Never>?
    /// Ajout en cours du rappel de chrono oublié.
    @ObservationIgnored private var forgottenTimerTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    
    // MARK: - User Defaults Keys
    private enum Keys {
        static let morningReminderEnabled = "morningReminderEnabled"
        static let eveningReminderEnabled = "eveningReminderEnabled"
        static let morningReminderTime = "morningReminderTime"
        static let eveningReminderTime = "eveningReminderTime"
        static let reminderDays = "reminderDays" // Jours sélectionnés pour les rappels
        static let timerReminderEnabled = "timerReminderEnabled"
    }
    
    // MARK: - Settings
    // Propriétés stockées, donc suivies par Observation : l'écran des rappels s'y lie
    // directement. Chaque changement est écrit dans UserDefaults puis replanifie.

    var morningReminderEnabled: Bool {
        didSet {
            UserDefaults.standard.set(morningReminderEnabled, forKey: Keys.morningReminderEnabled)
            scheduleNotifications()
        }
    }
    
    var eveningReminderEnabled: Bool {
        didSet {
            UserDefaults.standard.set(eveningReminderEnabled, forKey: Keys.eveningReminderEnabled)
            scheduleNotifications()
        }
    }
    
    /// Prévient quand une session de chrono semble oubliée. Activé par défaut.
    var timerReminderEnabled: Bool {
        didSet {
            UserDefaults.standard.set(timerReminderEnabled, forKey: Keys.timerReminderEnabled)
            refreshForgottenTimerReminder()
        }
    }

    var morningReminderTime: Date {
        didSet {
            UserDefaults.standard.set(morningReminderTime.timeIntervalSince1970, forKey: Keys.morningReminderTime)
            scheduleNotifications()
        }
    }
    
    var eveningReminderTime: Date {
        didSet {
            UserDefaults.standard.set(eveningReminderTime.timeIntervalSince1970, forKey: Keys.eveningReminderTime)
            scheduleNotifications()
        }
    }
    
    /// Jours où les rappels sont actifs (Lundi à Dimanche)
    var reminderDays: [Bool] {
        didSet {
            if let data = try? JSONEncoder().encode(reminderDays) {
                UserDefaults.standard.set(data, forKey: Keys.reminderDays)
            }
            scheduleNotifications()
        }
    }

    /// Heure enregistrée, ou heure par défaut (8 h 00 le matin, 17 h 30 le soir).
    private static func storedTime(forKey key: String, defaultHour: Int, defaultMinute: Int) -> Date {
        if let interval = UserDefaults.standard.object(forKey: key) as? Double {
            return Date(timeIntervalSince1970: interval)
        }
        var components = DateComponents()
        components.hour = defaultHour
        components.minute = defaultMinute
        return Calendar.current.date(from: components) ?? Date()
    }

    /// Jours enregistrés, ou lundi à vendredi par défaut.
    private static func storedReminderDays() -> [Bool] {
        if let data = UserDefaults.standard.data(forKey: Keys.reminderDays),
           let days = try? JSONDecoder().decode([Bool].self, from: data),
           days.count == 7 {
            return days
        }
        return [true, true, true, true, true, false, false]
    }
    
    // Noms des jours pour l'affichage - locale-aware
    static var dayNames: [String] {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        // Calendar weekday symbols start from Sunday, rotate to start from Monday
        var symbols = formatter.standaloneWeekdaySymbols ?? ["Dimanche", "Lundi", "Mardi", "Mercredi", "Jeudi", "Vendredi", "Samedi"]
        let sunday = symbols.removeFirst()
        symbols.append(sunday)
        return symbols.map { $0.capitalized }
    }
    static var shortDayNames: [String] {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        var symbols = formatter.shortStandaloneWeekdaySymbols ?? ["Dim", "Lun", "Mar", "Mer", "Jeu", "Ven", "Sam"]
        let sunday = symbols.removeFirst()
        symbols.append(sunday)
        return symbols
    }
    
    // MARK: - Notification Identifiers
    private enum NotificationID {
        /// Anciens rappels répétés (un par jour de semaine) : supprimés à chaque replanification.
        static let morningReminder = "com.worktimer.morning-reminder"
        static let eveningReminder = "com.worktimer.evening-reminder"
        static let forgottenTimer = "com.worktimer.forgotten-timer"

        static var legacyReminders: [String] {
            (0..<7).flatMap { ["\(morningReminder)-\($0)", "\(eveningReminder)-\($0)"] }
        }
    }
    
    // MARK: - Initialization
    private init() {
        // Valeurs lues une fois ici ; l'affectation dans init ne déclenche pas didSet.
        let defaults = UserDefaults.standard
        morningReminderEnabled = defaults.bool(forKey: Keys.morningReminderEnabled)
        eveningReminderEnabled = defaults.bool(forKey: Keys.eveningReminderEnabled)
        timerReminderEnabled = defaults.object(forKey: Keys.timerReminderEnabled) as? Bool ?? true
        morningReminderTime = Self.storedTime(forKey: Keys.morningReminderTime, defaultHour: 8, defaultMinute: 0)
        eveningReminderTime = Self.storedTime(forKey: Keys.eveningReminderTime, defaultHour: 17, defaultMinute: 30)
        reminderDays = Self.storedReminderDays()
        checkAuthorizationStatus()
        observeAppEvents()
    }

    /// Les rappels ponctuels sont recalculés au retour au premier plan (nouveau jour,
    /// langue changée) et après chaque écriture de journées, locale ou reçue d'iCloud.
    /// Le lancement passe par `refreshForgottenTimerReminder()` (WorkTimerApp).
    private func observeAppEvents() {
        let center = NotificationCenter.default
        for name in [UIApplication.willEnterForegroundNotification, .workDaysDidChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleNotifications() }
            })
        }
    }
    
    // MARK: - Authorization
    func requestAuthorization() async -> Bool {
        do {
            let options: UNAuthorizationOptions = [.alert, .sound, .badge]
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: options)
            
            await MainActor.run {
                self.isAuthorized = granted
            }
            
            if granted {
                scheduleNotifications()
                refreshForgottenTimerReminder()
            }
            
            return granted
        } catch {
            AppLogger.error("Notification authorization request failed", category: AppLogger.general, error: error)
            return false
        }
    }
    
    func checkAuthorizationStatus() {
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            self.isAuthorized = settings.authorizationStatus == .authorized
        }
    }
    
    // MARK: - Scheduling

    /// Replanifie les rappels d'arrivée et de départ des 7 prochains jours.
    /// Les demandes rapprochées sont regroupées : seule la dernière va au bout.
    func scheduleNotifications() {
        let previous = reminderTask
        previous?.cancel()
        reminderTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await replanReminders()
        }
    }

    /// Notifications ponctuelles plutôt que répétées : chaque jour est décidé selon
    /// l'horaire, les absences, les entrées et le chrono. Le texte est relu à chaque
    /// passage, donc toujours dans la langue actuelle de l'app.
    private func replanReminders() async {
        let center = UNUserNotificationCenter.current()

        // Retirer les anciens rappels répétés et tous les rappels ponctuels en attente.
        let pending = await center.pendingNotificationRequests()
        guard !Task.isCancelled else { return }
        let planned = pending.map(\.identifier).filter { $0.hasPrefix(ReminderPlanning.identifierPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: NotificationID.legacyReminders + planned)

        let settings = await center.notificationSettings()
        isAuthorized = settings.authorizationStatus == .authorized
        guard isAuthorized, !Task.isCancelled else {
            refreshPendingNotifications()
            return
        }

        // Libellés des boutons d'action relus dans la langue actuelle de l'app.
        ReminderNotificationAction.registerCategories(center: center)

        let calendar = Calendar.current
        let now = Date()
        let isTimerRunning = TimerManager.shared.isActive
        let reminderSettings = currentReminderSettings(calendar: calendar)
        let entries = reminderSettings.hasEnabledReminder
            ? upcomingEntries(from: now, calendar: calendar)
            : []
        let holidays = Self.upcomingHolidays(UserSettings.shared.activeHolidays, from: now, calendar: calendar)
        let reminders = ReminderPlanning.plan(
            settings: reminderSettings,
            entries: entries,
            isTimerRunning: isTimerRunning,
            now: now,
            calendar: calendar,
            expectedHours: { UserSettings.shared.expectedDailyHours(for: $0, calendar: calendar) },
            isHoliday: { holidays.contains(calendar.startOfDay(for: $0)) }
        )

        for reminder in reminders {
            guard !Task.isCancelled else { return }
            let content = UNMutableNotificationContent()
            switch reminder.kind {
            case .arrival:
                content.title = "notification.morning.title".localized
                content.body = "notification.morning.body".localized
            case .departure:
                content.title = "notification.evening.title".localized
                content.body = "notification.evening.body".localized
            }
            content.sound = .default
            content.badge = 1
            if let category = ReminderNotificationAction.categoryIdentifier(
                for: reminder.kind,
                day: reminder.day,
                today: calendar.startOfDay(for: now),
                isTimerRunning: isTimerRunning
            ) {
                content.categoryIdentifier = category
                // Session visée par « Pointer le départ » : une notification restée dans
                // le Centre de notifications n'arrêtera pas une session plus récente.
                content.userInfo = ReminderNotificationAction.userInfo(sessionStart: TimerManager.shared.startDate)
            }

            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireDate)
            let request = UNNotificationRequest(
                identifier: reminder.identifier,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            )

            do {
                try await center.add(request)
            } catch {
                AppLogger.error("Erreur lors de la planification", category: AppLogger.general, error: error)
            }
        }

        // Mettre à jour la liste des notifications en attente
        refreshPendingNotifications()
    }

    /// Réglages actuels (heures, activation, jours) pour la logique pure.
    private func currentReminderSettings(calendar: Calendar) -> ReminderPlanning.Settings {
        let morning = calendar.dateComponents([.hour, .minute], from: morningReminderTime)
        let evening = calendar.dateComponents([.hour, .minute], from: eveningReminderTime)
        return ReminderPlanning.Settings(
            arrival: .init(isEnabled: morningReminderEnabled, hour: morning.hour ?? 8, minute: morning.minute ?? 0),
            departure: .init(isEnabled: eveningReminderEnabled, hour: evening.hour ?? 17, minute: evening.minute ?? 30),
            activeDays: reminderDays
        )
    }

    /// Fériés de `schedule` (`activeHolidays`, nil hors Pro) sur l'horizon planifié, ramenés au début du jour.
    /// Un 1er mai férié l'après-midi seulement reste un jour travaillé.
    static func upcomingHolidays(_ schedule: HolidaySchedule?, from now: Date, calendar: Calendar) -> Set<Date> {
        guard let schedule else { return [] }
        let start = calendar.startOfDay(for: now)
        let last = calendar.date(byAdding: .day, value: ReminderPlanning.horizonDays, to: start) ?? start
        let years = Set([start, last].map { calendar.component(.year, from: $0) })
        return Set(years.flatMap { schedule.holidays(in: $0) }
            .filter { !$0.isAfternoonOnly }
            .map { calendar.startOfDay(for: $0.date) })
    }

    /// Entrées des jours planifiés, lues dans le contexte principal de l'app (lecture seule).
    private func upcomingEntries(from now: Date, calendar: Calendar) -> [ReminderPlanning.Entry] {
        guard let context = AppModelContainer.shared?.mainContext else { return [] }
        let start = calendar.startOfDay(for: now)
        guard let end = calendar.date(byAdding: .day, value: ReminderPlanning.horizonDays, to: start) else { return [] }

        let predicate = #Predicate<WorkDay> {
            $0.date >= start &&
            $0.date < end &&
            !$0.isDeleted
        }
        do {
            return try context.fetch(FetchDescriptor<WorkDay>(predicate: predicate)).map {
                ReminderPlanning.Entry(date: $0.date, type: $0.type, endTime: $0.endTime)
            }
        } catch {
            AppLogger.error("Lecture des journées pour les rappels impossible", category: AppLogger.general, error: error)
            return []
        }
    }
    
    // MARK: - Chrono oublié

    /// Aligne l'unique rappel de chrono oublié sur la session en cours. L'état
    /// est relu après l'attente : un arrêt survenu entre-temps ne laisse aucun rappel.
    func refreshForgottenTimerReminder() {
        // Appelée au lancement et à chaque changement d'état du chrono
        // (TimerManager.persist) : le rappel d'arrivée du jour en dépend aussi.
        scheduleNotifications()

        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [NotificationID.forgottenTimer])

        forgottenTimerTask = Task {
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .authorized,
                  timerReminderEnabled,
                  let fireDate = TimerManager.shared.forgottenReminderDate
            else { return }

            let delay = fireDate.timeIntervalSinceNow
            guard delay > 0 else { return }

            let content = UNMutableNotificationContent()
            content.title = "notification.timer.title".localized
            content.body = "notification.timer.body".localized
            content.sound = .default
            // Pas de bouton « Pointer le départ » : ce rappel arrive au moins 2 h après
            // l'heure de départ prévue, l'heure du toucher serait donc fausse. Un toucher
            // ouvre l'app, où l'arrêt passe par la fiche d'édition de l'heure de fin.

            let request = UNNotificationRequest(
                identifier: NotificationID.forgottenTimer,
                content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
            )

            do {
                try await center.add(request)
            } catch {
                AppLogger.error("Forgotten timer reminder failed", category: AppLogger.general, error: error)
            }
        }
    }

    /// Après une action de rappel traitée en arrière-plan : replanifie et attend la fin,
    /// car iOS peut suspendre l'app dès que le délégué a répondu. Une replanification
    /// lancée entre-temps (`TimerManager.persist`) remplace les tâches : on attend la dernière.
    /// Le statut Pro est d'abord vérifié s'il n'est pas encore connu (première ouverture en
    /// arrière-plan après une mise à jour) : les fériés ne sont sautés qu'en Pro, et la
    /// planification qui suit, la dernière, part ainsi du vrai statut.
    func refreshRemindersAndWait() async {
        await StoreManager.shared.waitForInitialStatusIfUnknown()
        refreshForgottenTimerReminder()
        while true {
            let reminder = reminderTask
            let forgotten = forgottenTimerTask
            await reminder?.value
            await forgotten?.value
            if reminder == reminderTask && forgotten == forgottenTimerTask { return }
        }
    }

    // MARK: - Management
    func refreshPendingNotifications() {
        Task {
            let requests = await UNUserNotificationCenter.current().pendingNotificationRequests()
            self.pendingNotifications = requests
        }
    }
    
    func cancelAllNotifications() {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        pendingNotifications = []
    }
    
    func clearBadge() {
        UNUserNotificationCenter.current().setBadgeCount(0) { error in
            if let error = error {
                AppLogger.error("Erreur lors de la suppression du badge: \(error)", category: AppLogger.general)
            }
        }
    }
    
    // MARK: - Test Notification
    func sendTestNotification() {
        let content = UNMutableNotificationContent()
        content.title = "notification.test.title".localized
        content.body = "notification.test.body".localized
        content.sound = .default
        
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: Self.testNotificationDelay, repeats: false)
        let request = UNNotificationRequest(identifier: "test-notification", content: content, trigger: trigger)
        
        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                AppLogger.error("Erreur test notification: \(error)", category: AppLogger.general)
            }
        }
    }
}

// MARK: - Planification des rappels (logique pure)

/// Décide quels rappels d'arrivée et de départ programmer pour les prochains jours.
/// Aucun état global : toutes les données sont passées en paramètres (testable).
enum ReminderPlanning {
    /// Jours planifiés à l'avance, aujourd'hui compris (14 demandes au plus, limite iOS : 64).
    static let horizonDays = 7
    /// Préfixe des identifiants des rappels ponctuels.
    static let identifierPrefix = "com.worktimer.reminder."

    enum Kind: String, CaseIterable, Sendable {
        case arrival
        case departure
    }

    /// Un rappel : activation et heure locale.
    struct Slot: Equatable, Sendable {
        var isEnabled: Bool
        var hour: Int
        var minute: Int
    }

    struct Settings: Equatable, Sendable {
        var arrival: Slot
        var departure: Slot
        /// Jours choisis dans les réglages des rappels (lundi = 0 … dimanche = 6).
        var activeDays: [Bool]

        var hasEnabledReminder: Bool { arrival.isEnabled || departure.isEnabled }
    }

    /// Ce que la planification doit savoir d'une entrée.
    struct Entry: Equatable, Sendable {
        var date: Date
        var type: WorkDayType
        var endTime: Date?
    }

    struct Reminder: Equatable, Sendable {
        let kind: Kind
        /// Début du jour concerné.
        let day: Date
        let fireDate: Date
        let identifier: String
    }

    /// Types qui couvrent la journée entière : aucun pointage n'est attendu.
    /// La formation est saisie pour toute la journée, sans heures.
    /// La demi-journée de congé laisse l'autre moitié à pointer.
    static func coversWholeDay(_ type: WorkDayType) -> Bool {
        switch type {
        case .vacation, .sickLeave, .holiday, .compensatory, .training:
            return true
        case .work, .halfDayVacation:
            return false
        }
    }

    /// Rappels à programmer, triés par date.
    /// - Jours sautés : non choisis dans les réglages, non travaillés selon l'horaire
    ///   (`expectedHours` nul), fériés du canton (`isHoliday`, début du jour),
    ///   ou couverts par une absence d'une journée entière.
    /// - Arrivée sautée si une entrée existe déjà ce jour-là, ou aujourd'hui si le chrono tourne.
    /// - Départ sauté si une plage de travail terminée existe déjà ce jour-là, sauf s'il reste
    ///   une plage ouverte ou si le chrono tourne aujourd'hui (plusieurs plages par jour).
    /// - Heures déjà passées ignorées.
    static func plan(
        settings: Settings,
        entries: [Entry],
        isTimerRunning: Bool,
        now: Date,
        calendar: Calendar,
        horizonDays: Int = ReminderPlanning.horizonDays,
        expectedHours: (Date) -> Double,
        isHoliday: (Date) -> Bool = { _ in false }
    ) -> [Reminder] {
        guard settings.hasEnabledReminder, horizonDays > 0 else { return [] }

        let today = calendar.startOfDay(for: now)
        let entriesByDay = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.date) }
        var reminders: [Reminder] = []

        for offset in 0..<horizonDays {
            guard let shifted = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let day = calendar.startOfDay(for: shifted)

            let weekdayIndex = UserSettings.weekdayIndex(for: day, calendar: calendar)
            guard settings.activeDays.indices.contains(weekdayIndex),
                  settings.activeDays[weekdayIndex],
                  expectedHours(day) > 0,
                  !isHoliday(day)
            else { continue }

            let dayEntries = entriesByDay[day] ?? []
            guard !dayEntries.contains(where: { coversWholeDay($0.type) }) else { continue }

            let timerRunsToday = offset == 0 && isTimerRunning
            if settings.arrival.isEnabled, dayEntries.isEmpty, !timerRunsToday,
               let reminder = makeReminder(.arrival, slot: settings.arrival, on: day, after: now, calendar: calendar) {
                reminders.append(reminder)
            }

            // Une plage du matin terminée n'empêche pas le départ si une autre plage reste ouverte.
            let hasFinishedEntry = dayEntries.contains { $0.type == .work && $0.endTime != nil }
            let hasOpenEntry = dayEntries.contains { $0.type == .work && $0.endTime == nil }
            let dayIsDone = hasFinishedEntry && !hasOpenEntry && !timerRunsToday
            if settings.departure.isEnabled, !dayIsDone,
               let reminder = makeReminder(.departure, slot: settings.departure, on: day, after: now, calendar: calendar) {
                reminders.append(reminder)
            }
        }

        return reminders.sorted { $0.fireDate < $1.fireDate }
    }

    /// Identifiant stable par type et par jour, p. ex. « com.worktimer.reminder.arrival.2026-12-07 ».
    static func identifier(for kind: Kind, day: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        let key = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return "\(identifierPrefix)\(kind.rawValue).\(key)"
    }

    private static func makeReminder(
        _ kind: Kind,
        slot: Slot,
        on day: Date,
        after now: Date,
        calendar: Calendar
    ) -> Reminder? {
        guard let fireDate = calendar.date(bySettingHour: slot.hour, minute: slot.minute, second: 0, of: day),
              fireDate > now
        else { return nil }
        return Reminder(
            kind: kind,
            day: day,
            fireDate: fireDate,
            identifier: identifier(for: kind, day: day, calendar: calendar)
        )
    }
}

// MARK: - Actions des rappels

/// Boutons « Pointer l'arrivée » / « Pointer le départ » des notifications de rappel.
/// Les actions s'exécutent sans ouvrir l'app (pas d'option `.foreground`) : la commande
/// est rapide, locale (chrono et base SwiftData) et n'a besoin d'aucune interface.
/// Le rappel de chrono oublié n'a volontairement aucun bouton (heure du toucher trop tardive).
enum ReminderNotificationAction {
    static let arrivalCategory = "com.worktimer.category.arrival"
    static let departureCategory = "com.worktimer.category.departure"
    static let clockInAction = "com.worktimer.action.clock-in"
    static let clockOutAction = "com.worktimer.action.clock-out"
    /// Clé `userInfo` : début de la session en cours lors de la planification (secondes 1970).
    static let sessionStartKey = "sessionStart"
    /// Tolérance de comparaison (la date est stockée en secondes à virgule).
    private static let sessionMatchTolerance: TimeInterval = 1

    /// Catégories enregistrées au lancement et à chaque replanification (langue actuelle).
    static func registerCategories(center: UNUserNotificationCenter = .current()) {
        center.setNotificationCategories(categories())
    }

    static func categories() -> Set<UNNotificationCategory> {
        let clockIn = UNNotificationAction(
            identifier: clockInAction,
            title: "timer.clockIn".localized,
            options: [],
            icon: UNNotificationActionIcon(systemImageName: "play.fill")
        )
        let clockOut = UNNotificationAction(
            identifier: clockOutAction,
            title: "timer.clockOut".localized,
            options: [],
            icon: UNNotificationActionIcon(systemImageName: "stop.fill")
        )
        return [
            UNNotificationCategory(identifier: arrivalCategory, actions: [clockIn], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: departureCategory, actions: [clockOut], intentIdentifiers: [], options: [])
        ]
    }

    /// `userInfo` d'un rappel : début de la session en cours, vide sans session.
    static func userInfo(sessionStart: Date?) -> [AnyHashable: Any] {
        guard let sessionStart else { return [:] }
        return [sessionStartKey: sessionStart.timeIntervalSince1970]
    }

    /// Début de session lu dans le `userInfo` d'une notification reçue.
    static func sessionStart(from userInfo: [AnyHashable: Any]) -> Date? {
        guard let interval = userInfo[sessionStartKey] as? TimeInterval else { return nil }
        return Date(timeIntervalSince1970: interval)
    }

    /// Catégorie d'un rappel planifié, `nil` sans bouton.
    /// - Arrivée : bouton si aucun chrono ne tourne (sinon « Pointer l'arrivée » ne ferait rien).
    /// - Départ : bouton seulement aujourd'hui et chrono en cours. Chaque changement du chrono
    ///   replanifie les rappels, donc l'état est à jour ; sans session, le départ se saisit à la main.
    static func categoryIdentifier(
        for kind: ReminderPlanning.Kind,
        day: Date,
        today: Date,
        isTimerRunning: Bool
    ) -> String? {
        switch kind {
        case .arrival:
            return isTimerRunning ? nil : arrivalCategory
        case .departure:
            return isTimerRunning && day == today ? departureCategory : nil
        }
    }

    /// Commande du chrono correspondant au bouton touché ; `nil` pour un toucher
    /// sur la notification elle-même ou sa suppression.
    static func command(forActionIdentifier identifier: String) -> TimerWidgetAction? {
        switch identifier {
        case clockInAction: return .start
        case clockOutAction: return .stop
        default: return nil
        }
    }

    /// Exécute la commande par le même chemin que le widget Chrono.
    /// « Pointer le départ » n'arrête que la session pour laquelle le rappel a été
    /// planifié (`sessionStart`) : une ancienne notification restée affichée ne doit
    /// ni effacer ni couper une session démarrée depuis.
    /// Renvoie `false` si l'identifiant ne correspond à aucun bouton ou si la session diffère.
    @MainActor
    @discardableResult
    static func perform(
        actionIdentifier: String,
        sessionStart: Date?,
        timer: TimerManager,
        container: ModelContainer?,
        at now: Date = Date()
    ) -> Bool {
        guard let command = command(forActionIdentifier: actionIdentifier) else { return false }
        if command == .stop {
            guard let sessionStart, let current = timer.startDate,
                  abs(current.timeIntervalSince(sessionStart)) < sessionMatchTolerance
            else {
                AppLogger.info("Pointer le départ ignoré : rappel d'une autre session", category: AppLogger.general)
                return false
            }
        }
        TimerIntentHandler.perform(command, timer: timer, container: container, at: now)
        return true
    }

    /// Réponse du délégué de notifications de l'app.
    @MainActor
    static func handle(actionIdentifier: String, sessionStart: Date?) async {
        guard perform(
            actionIdentifier: actionIdentifier,
            sessionStart: sessionStart,
            timer: .shared,
            container: AppModelContainer.shared
        ) else { return }
        await NotificationService.shared.refreshRemindersAndWait()
    }
}
