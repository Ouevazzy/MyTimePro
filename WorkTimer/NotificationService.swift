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
    var morningReminderEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.morningReminderEnabled) }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.morningReminderEnabled)
            scheduleNotifications()
        }
    }
    
    var eveningReminderEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.eveningReminderEnabled) }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.eveningReminderEnabled)
            scheduleNotifications()
        }
    }
    
    /// Prévient quand une session de chrono semble oubliée. Activé par défaut.
    var timerReminderEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Keys.timerReminderEnabled) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.timerReminderEnabled)
            refreshForgottenTimerReminder()
        }
    }

    var morningReminderTime: Date {
        get {
            if let interval = UserDefaults.standard.object(forKey: Keys.morningReminderTime) as? Double {
                return Date(timeIntervalSince1970: interval)
            }
            // Défaut: 8h00
            var components = DateComponents()
            components.hour = 8
            components.minute = 0
            return Calendar.current.date(from: components) ?? Date()
        }
        set {
            UserDefaults.standard.set(newValue.timeIntervalSince1970, forKey: Keys.morningReminderTime)
            scheduleNotifications()
        }
    }
    
    var eveningReminderTime: Date {
        get {
            if let interval = UserDefaults.standard.object(forKey: Keys.eveningReminderTime) as? Double {
                return Date(timeIntervalSince1970: interval)
            }
            // Défaut: 17h30
            var components = DateComponents()
            components.hour = 17
            components.minute = 30
            return Calendar.current.date(from: components) ?? Date()
        }
        set {
            UserDefaults.standard.set(newValue.timeIntervalSince1970, forKey: Keys.eveningReminderTime)
            scheduleNotifications()
        }
    }
    
    /// Jours où les rappels sont actifs (Lundi à Dimanche)
    var reminderDays: [Bool] {
        get {
            if let data = UserDefaults.standard.data(forKey: Keys.reminderDays),
               let days = try? JSONDecoder().decode([Bool].self, from: data) {
                return days
            }
            // Par défaut : Lundi à Vendredi activés
            return [true, true, true, true, true, false, false]
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: Keys.reminderDays)
            }
            scheduleNotifications()
        }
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

        let calendar = Calendar.current
        let now = Date()
        let reminderSettings = currentReminderSettings(calendar: calendar)
        let entries = reminderSettings.hasEnabledReminder
            ? upcomingEntries(from: now, calendar: calendar)
            : []
        let holidays = upcomingHolidays(from: now, calendar: calendar)
        let reminders = ReminderPlanning.plan(
            settings: reminderSettings,
            entries: entries,
            isTimerRunning: TimerManager.shared.isActive,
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

    /// Fériés du canton choisi (si la fonction est active) sur l'horizon planifié, ramenés au début du jour.
    /// Un 1er mai férié l'après-midi seulement reste un jour travaillé.
    private func upcomingHolidays(from now: Date, calendar: Calendar) -> Set<Date> {
        guard let region = UserSettings.shared.activeHolidayRegion else { return [] }
        let start = calendar.startOfDay(for: now)
        let last = calendar.date(byAdding: .day, value: ReminderPlanning.horizonDays, to: start) ?? start
        let years = Set([start, last].map { calendar.component(.year, from: $0) })
        return Set(years.flatMap { region.holidays(in: $0) }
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

        Task {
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

// MARK: - SwiftUI View for Notification Settings
struct NotificationSettingsView: View {
    @Environment(\.openURL) private var openURL
    @State private var notificationService = NotificationService.shared
    @State private var showingAuthorizationAlert = false
    @State private var reminderDays: [Bool] = NotificationService.shared.reminderDays
    @State private var showTestSentAlert = false
    
    // États locaux pour forcer le rafraîchissement
    @State private var morningEnabled = NotificationService.shared.morningReminderEnabled
    @State private var eveningEnabled = NotificationService.shared.eveningReminderEnabled
    @State private var morningTime = NotificationService.shared.morningReminderTime
    @State private var eveningTime = NotificationService.shared.eveningReminderTime
    @State private var timerReminderEnabled = NotificationService.shared.timerReminderEnabled

    private var activeReminderDaysCount: Int {
        reminderDays.filter { $0 }.count
    }
    
    var body: some View {
        List {
            // Section autorisation
            Section {
                HStack {
                    Image(systemName: notificationService.isAuthorized ? "bell.badge.fill" : "bell.slash.fill")
                        .foregroundStyle(notificationService.isAuthorized ? .green : .red)
                        .font(.title2)
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text("notification.title".localized)
                            .font(.headline)
                        Text(notificationService.isAuthorized ? "notification.authorized".localized : "notification.unauthorized".localized)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    
                    Spacer()
                    
                    if !notificationService.isAuthorized {
                        Button("notification.authorize".localized) {
                            Task {
                                let granted = await notificationService.requestAuthorization()
                                if !granted {
                                    showingAuthorizationAlert = true
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("notification.section.authorization".localized)
            }
            
            // Section jours de rappel
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text("notification.section.activeDays".localized)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    
                    HStack(spacing: 8) {
                        ForEach(0..<7, id: \.self) { index in
                            DayToggleButton(
                                day: NotificationService.shortDayNames[index],
                                accessibilityName: NotificationService.dayNames[index],
                                isSelected: reminderDays[index],
                                isEnabled: notificationService.isAuthorized
                            ) {
                                reminderDays[index].toggle()
                                notificationService.reminderDays = reminderDays
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("notification.section.notificationDays".localized)
            } footer: {
                Text("notification.section.selectDaysHelp".localized)
            }
            
            // Section rappel matin
            Section {
                Toggle(isOn: $morningEnabled) {
                    Label("notification.reminder.morning".localized, systemImage: "sunrise.fill")
                }
                .disabled(!notificationService.isAuthorized)
                .onChange(of: morningEnabled) { _, newValue in
                    notificationService.morningReminderEnabled = newValue
                }
                
                if morningEnabled {
                    DatePicker(
                        "notification.reminder.time".localized,
                        selection: $morningTime,
                        displayedComponents: .hourAndMinute
                    )
                    .disabled(!notificationService.isAuthorized)
                    .onChange(of: morningTime) { _, newValue in
                        notificationService.morningReminderTime = newValue
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            } header: {
                Text("notification.reminder.arrival".localized)
            } footer: {
                if morningEnabled {
                    Text(scheduleSummary)
                }
            }
            .animation(DS.Animation.micro, value: morningEnabled)
            
            // Section rappel soir
            Section {
                Toggle(isOn: $eveningEnabled) {
                    Label("notification.reminder.evening".localized, systemImage: "sunset.fill")
                }
                .disabled(!notificationService.isAuthorized)
                .onChange(of: eveningEnabled) { _, newValue in
                    notificationService.eveningReminderEnabled = newValue
                }
                
                if eveningEnabled {
                    DatePicker(
                        "notification.reminder.time".localized,
                        selection: $eveningTime,
                        displayedComponents: .hourAndMinute
                    )
                    .disabled(!notificationService.isAuthorized)
                    .onChange(of: eveningTime) { _, newValue in
                        notificationService.eveningReminderTime = newValue
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            } header: {
                Text("notification.reminder.departure".localized)
            } footer: {
                if eveningEnabled {
                    Text(scheduleSummary)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: eveningEnabled)
            
            // Section chrono oublié
            Section {
                Toggle(isOn: $timerReminderEnabled) {
                    Label("notification.reminder.timer".localized, systemImage: "timer")
                }
                .disabled(!notificationService.isAuthorized)
                .onChange(of: timerReminderEnabled) { _, newValue in
                    notificationService.timerReminderEnabled = newValue
                }
            } footer: {
                Text("notification.reminder.timer.help".localized)
            }

            // Section test
            Section {
                Button {
                    notificationService.sendTestNotification()
                    Haptic.notification(.success)
                    showTestSentAlert = true
                } label: {
                    HStack {
                        Label("notification.test.send".localized, systemImage: "paperplane.fill")
                        Spacer()
                        Image(systemName: "arrow.right.circle")
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!notificationService.isAuthorized)
            } footer: {
                Text("notification.test.footer".localized)
            }
        }
        .navigationTitle("notification.title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .alert("notification.alert.disabled.title".localized, isPresented: $showingAuthorizationAlert) {
            Button("notification.alert.openSettings".localized) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
            Button("action.cancel".localized, role: .cancel) { }
        } message: {
            Text("notification.alert.disabled.message".localized)
        }
        .alert("notification.alert.sent.title".localized, isPresented: $showTestSentAlert) {
            Button("action.done".localized, role: .cancel) { }
        } message: {
            Text("notification.alert.sent.message".localized)
        }
        .onAppear {
            notificationService.checkAuthorizationStatus()
            reminderDays = notificationService.reminderDays
            morningEnabled = notificationService.morningReminderEnabled
            eveningEnabled = notificationService.eveningReminderEnabled
            morningTime = notificationService.morningReminderTime
            eveningTime = notificationService.eveningReminderTime
            timerReminderEnabled = notificationService.timerReminderEnabled
        }
    }

    private var scheduleSummary: String {
        "notification.reminder.scheduleSummary".localized(
            activeReminderDaysCount,
            activeReminderDaysCount == 1 ? "time.day".localized : "time.days".localized
        )
    }
}

// MARK: - Day Toggle Button
struct DayToggleButton: View {
    let day: String
    let accessibilityName: String
    let isSelected: Bool
    let isEnabled: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: {
            action()
        }) {
            Text(day)
                .font(.caption)
                .fontWeight(isSelected ? .bold : .regular)
                .foregroundStyle(isSelected ? .white : (isEnabled ? .primary : .secondary))
                .frame(width: 40, height: 40)
                .background(
                    Circle()
                        .fill(isSelected ? Color.blue : Color(.systemGray5))
                )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1.0 : 0.5)
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(isSelected ? "notification.day.selected".localized : "notification.day.notSelected".localized)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

#Preview {
    NavigationStack {
        NotificationSettingsView()
    }
}
