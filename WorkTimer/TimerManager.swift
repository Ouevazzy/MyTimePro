//
//  TimerManager.swift
//  WorkTimer
//
//  Chronomètre en direct : pointage arrivée/départ avec compteur qui tourne.
//  L'état est persisté dans UserDefaults pour survivre à la fermeture de l'app.
//

import SwiftUI
import SwiftData
import WidgetKit

/// Source de vérité unique du chronomètre « en direct ».
///
/// Contrairement à la saisie manuelle (début/fin figés), ce gestionnaire mesure
/// une session de travail en cours : heure de pointage, temps de pause cumulé et
/// pause courante éventuelle. Au départ, il matérialise la session mesurée en une
/// entrée `WorkDay` enregistrée, puis se réinitialise.
@Observable
final class TimerManager {

    // MARK: - Singleton
    static let shared = TimerManager()

    // MARK: - State
    enum RunState: Equatable { case idle, running, paused }

    /// Instant de pointage de l'arrivée. `nil` = aucune session en cours.
    private(set) var startDate: Date?
    /// Secondes de pause déjà cumulées (pauses terminées).
    private(set) var pausedAccumulated: TimeInterval = 0
    /// Début de la pause courante, si l'utilisateur est en pause.
    private(set) var pauseStartedAt: Date?

    /// Durée minimale d'une session pour être enregistrée (évite les pointages accidentels).
    private let minimumSessionSeconds: TimeInterval = 60
    /// Au-delà, la session est presque toujours un oubli : elle n'est pas
    /// enregistrée telle quelle (limite identique à `WorkDay.isValid`).
    static let maximumSessionSeconds: TimeInterval = 24 * 3600
    /// Marge après la fin théorique : couvre une pause de midi non pointée.
    static let reminderGraceSeconds: TimeInterval = 2 * 3600
    /// Durée retenue quand aucun horaire n'est prévu ce jour-là.
    private static let fallbackReminderHours: Double = 8

    // MARK: - Persistence
    private enum Keys {
        static let startDate = "liveTimer.startDate"
        static let pausedAccumulated = "liveTimer.pausedAccumulated"
        static let pauseStartedAt = "liveTimer.pauseStartedAt"
    }
    private let store = UserDefaults.standard

    // MARK: - Init
    private init() {
        load()
        publishSharedState()
    }

    // MARK: - Derived state
    var state: RunState {
        guard startDate != nil else { return .idle }
        return pauseStartedAt == nil ? .running : .paused
    }

    var isActive: Bool { startDate != nil }

    /// Moment où une session semble oubliée : horaire du jour + pauses + marge.
    static func forgottenReminderDate(
        start: Date,
        expectedHours: Double,
        pausedSeconds: TimeInterval
    ) -> Date {
        let workHours = expectedHours > 0 ? expectedHours : fallbackReminderHours
        return start.addingTimeInterval(workHours * 3600 + pausedSeconds + reminderGraceSeconds)
    }

    /// Date du rappel pour la session en cours, `nil` sans session.
    var forgottenReminderDate: Date? {
        guard let start = startDate else { return nil }
        return Self.forgottenReminderDate(
            start: start,
            expectedHours: UserSettings.shared.expectedDailyHours(for: start),
            pausedSeconds: pausedAccumulated
        )
    }

    /// Vrai si la session dépasse la durée maximale enregistrable.
    func exceedsMaximumDuration(at now: Date = Date()) -> Bool {
        guard let start = startDate else { return false }
        return now.timeIntervalSince(start) > Self.maximumSessionSeconds
    }

    /// Secondes travaillées (brut − pauses) à l'instant donné.
    func workedSeconds(at now: Date = Date()) -> TimeInterval {
        guard let start = startDate else { return 0 }
        let gross = max(0, now.timeIntervalSince(start))
        return max(0, gross - breakSeconds(at: now))
    }

    /// Secondes de pause totales (cumulées + pause courante) à l'instant donné.
    func breakSeconds(at now: Date = Date()) -> TimeInterval {
        var total = pausedAccumulated
        if let pauseStart = pauseStartedAt {
            total += max(0, now.timeIntervalSince(pauseStart))
        }
        return total
    }

    // MARK: - Objectif du jour

    /// Position par rapport à l'horaire prévu du jour.
    enum DailyGoal: Equatable {
        /// Heure à laquelle l'objectif sera atteint si le chrono continue de tourner.
        case reachedAt(Date)
        /// Objectif déjà atteint ; secondes travaillées au-delà de l'horaire prévu.
        case reached(overtimeSeconds: TimeInterval)
    }

    /// Cible du jour et heures déjà saisies, à partir des entrées enregistrées
    /// ce jour-là (la session en cours n'en fait pas encore partie).
    /// Mêmes règles que le solde du jour (`WorkTimeCalculations.dailyOvertimeSeconds`) :
    /// travail et formation comptent comme heures faites, une demi-journée de
    /// vacances divise la cible par deux, vacances ou férié l'annulent.
    static func dailyGoalBase(
        expectedHours: Double,
        entries: [WorkDay]
    ) -> (targetSeconds: TimeInterval, recordedSeconds: TimeInterval) {
        let active = entries.filter { !$0.isDeleted }
        let recorded = active
            .filter { ($0.type == .work || $0.type == .training) && $0.totalHours > 0 }
            .reduce(0.0) { $0 + $1.totalHours * 3600 }

        if active.contains(where: { $0.type == .vacation || $0.type == .holiday }) {
            return (0, recorded)
        }
        let halfDays = min(2, active.filter { $0.type == .halfDayVacation }.count)
        let target = max(0, expectedHours) * 3600 * (1 - Double(halfDays) / 2)
        return (target, recorded)
    }

    /// Heure d'atteinte de l'objectif du jour, ou dépassement s'il est déjà atteint.
    /// - Renvoie `nil` pour un jour non travaillé (cible nulle) et pendant une pause
    ///   tant que l'objectif n'est pas atteint : l'heure dépend alors de la reprise.
    static func dailyGoal(
        targetSeconds: TimeInterval,
        recordedSeconds: TimeInterval,
        sessionWorkedSeconds: TimeInterval,
        isPaused: Bool,
        now: Date
    ) -> DailyGoal? {
        guard targetSeconds > 0 else { return nil }
        let remaining = targetSeconds - max(0, recordedSeconds) - max(0, sessionWorkedSeconds)
        if remaining <= 0 {
            return .reached(overtimeSeconds: -remaining)
        }
        guard !isPaused else { return nil }
        return .reachedAt(now.addingTimeInterval(remaining))
    }

    // MARK: - Correction de l'heure d'arrivée

    /// Plage autorisée pour corriger l'heure d'arrivée d'une session en cours :
    /// - pas avant minuit de la veille, ni plus de 24 h en arrière (la session
    ///   deviendrait aussitôt impossible à enregistrer) ;
    /// - pas dans le futur, ni après le début de la pause en cours ;
    /// - assez tôt pour contenir les pauses déjà prises (leurs horaires ne sont
    ///   pas conservés, seulement leur durée), sinon le temps travaillé serait négatif.
    /// Renvoie `nil` si aucune heure ne respecte toutes ces bornes.
    static func startAdjustmentRange(
        now: Date,
        pauseStartedAt: Date?,
        pausedAccumulated: TimeInterval,
        calendar: Calendar = .current
    ) -> ClosedRange<Date>? {
        let today = calendar.startOfDay(for: now)
        let previousMidnight = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let lower = max(previousMidnight, now.addingTimeInterval(-maximumSessionSeconds))

        let latest = pauseStartedAt.map { min($0, now) } ?? now
        let upper = latest.addingTimeInterval(-max(0, pausedAccumulated))

        guard lower <= upper else { return nil }
        return lower...upper
    }

    /// Plage de correction de l'heure d'arrivée pour la session en cours, `nil` sans session.
    func startAdjustmentRange(now: Date = Date(), calendar: Calendar = .current) -> ClosedRange<Date>? {
        guard startDate != nil else { return nil }
        return Self.startAdjustmentRange(
            now: now,
            pauseStartedAt: pauseStartedAt,
            pausedAccumulated: pausedAccumulated,
            calendar: calendar
        )
    }

    // MARK: - Commands
    func start(at date: Date = Date()) {
        guard startDate == nil else { return }
        startDate = date
        pausedAccumulated = 0
        pauseStartedAt = nil
        persist()
    }

    func pause(at date: Date = Date()) {
        guard startDate != nil, pauseStartedAt == nil else { return }
        pauseStartedAt = date
        persist()
    }

    func resume(at date: Date = Date()) {
        guard let pauseStart = pauseStartedAt else { return }
        pausedAccumulated += max(0, date.timeIntervalSince(pauseStart))
        pauseStartedAt = nil
        persist()
    }

    /// Corrige l'heure d'arrivée de la session en cours (chrono lancé en retard).
    /// La date est ramenée dans `startAdjustmentRange` ; les pauses sont conservées.
    /// L'état est enregistré et publié au widget et à la montre comme les autres commandes.
    /// Renvoie `false` sans session en cours ou si aucune heure n'est possible.
    @discardableResult
    func adjustStart(to date: Date, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let range = startAdjustmentRange(now: now, calendar: calendar) else { return false }
        let clamped = min(max(date, range.lowerBound), range.upperBound)
        guard clamped != startDate else { return true }
        startDate = clamped
        persist()
        return true
    }

    func reset() {
        startDate = nil
        pausedAccumulated = 0
        pauseStartedAt = nil
        persist()
    }

    // MARK: - Finalisation

    enum StopResult: Equatable {
        case saved          // Une entrée WorkDay a été créée
        case tooShort       // Session trop courte, ignorée
        case tooLong        // Plus de 24 h : session conservée, heure de fin à corriger
        case notRunning     // Aucune session en cours
        case failed         // Erreur d'enregistrement
    }

    /// Clôture la session en cours et l'enregistre comme une entrée `WorkDay` de travail.
    /// Renvoie l'entrée créée (pour édition éventuelle) et le résultat de l'opération.
    @MainActor
    @discardableResult
    func stopAndSave(
        in context: ModelContext,
        at endDate: Date = Date(),
        calendar: Calendar = .current
    ) -> (workDay: WorkDay?, result: StopResult) {
        guard let start = startDate else { return (nil, .notRunning) }
        guard !exceedsMaximumDuration(at: endDate) else { return (nil, .tooLong) }

        let end = max(endDate, start)
        let totalBreak = breakSeconds(at: end)
        let worked = max(0, end.timeIntervalSince(start) - totalBreak)

        // Session trop courte (p. ex. pointage accidentel) : on annule sans enregistrer.
        guard worked >= minimumSessionSeconds else {
            reset()
            return (nil, .tooShort)
        }

        let dayDate = calendar.startOfDay(for: start)
        let workDay = WorkDay(date: dayDate, type: .work)
        workDay.updateData(startTime: start, endTime: end, breakDuration: totalBreak)

        do {
            context.insert(workDay)
            try WorkDayRepository(modelContext: context, calendar: calendar)
                .save(touching: [dayDate])
            Haptic.notification(.success)

            reset()
            return (workDay, .saved)
        } catch {
            context.rollback()
            ErrorManager.shared.handle(error, context: "TimerStopAndSave")
            return (nil, .failed)
        }
    }

    // MARK: - Persistence helpers
    private func persist() {
        if let startDate {
            store.set(startDate.timeIntervalSince1970, forKey: Keys.startDate)
        } else {
            store.removeObject(forKey: Keys.startDate)
        }
        store.set(pausedAccumulated, forKey: Keys.pausedAccumulated)
        if let pauseStartedAt {
            store.set(pauseStartedAt.timeIntervalSince1970, forKey: Keys.pauseStartedAt)
        } else {
            store.removeObject(forKey: Keys.pauseStartedAt)
        }

        publishSharedState()

        // Tient la montre informée de l'état du chrono.
        Task { @MainActor in
            PhoneWatchConnectivity.shared.pushSummary()
            NotificationService.shared.refreshForgottenTimerReminder()
        }
    }

    /// Publie l'état pour le widget « Chrono » et la commande du Centre de contrôle.
    /// Ne recharge que si l'état a changé.
    func publishSharedState() {
        let state = SharedTimerState(startDate: startDate, pausedAccumulated: pausedAccumulated, pauseStartedAt: pauseStartedAt)
        guard state != SharedTimerState.read() else { return }
        state.write()
        WidgetCenter.shared.reloadTimelines(ofKind: SharedTimerState.widgetKind)
        ControlCenter.shared.reloadControls(ofKind: SharedTimerState.controlKind)
    }

    private func load() {
        if store.object(forKey: Keys.startDate) != nil {
            let interval = store.double(forKey: Keys.startDate)
            startDate = interval > 0 ? Date(timeIntervalSince1970: interval) : nil
        }
        pausedAccumulated = max(0, store.double(forKey: Keys.pausedAccumulated))
        if store.object(forKey: Keys.pauseStartedAt) != nil {
            let interval = store.double(forKey: Keys.pauseStartedAt)
            pauseStartedAt = interval > 0 ? Date(timeIntervalSince1970: interval) : nil
        }
    }
}
