//
//  Corrections183ProTests.swift
//  WorkTimerTests
//
//  Statut Pro connu dès le lancement et fériés des rappels (1.8.3).
//

import Foundation
import Testing
@testable import WorkTimer

@MainActor
@Suite("Statut Pro au lancement et fériés des rappels")
struct Corrections183ProTests {
    /// Réglages isolés : ne touche ni aux réglages de l'app ni aux autres tests.
    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let name = "Corrections183ProTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        body(defaults)
    }

    private var calendar: Calendar { SwissHolidayCalendar.gregorian }

    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    // MARK: - Dernier statut Pro connu

    @Test("Sans vérification enregistrée, l'app démarre en gratuit et le statut reste à vérifier")
    func unknownStatusIsFree() {
        withDefaults { defaults in
            #expect(StoreManager.lastKnownProStatus(in: defaults) == false)
            #expect(StoreManager.hasRememberedProStatus(in: defaults) == false)
        }
    }

    @Test("Le dernier statut vérifié est repris, et un retrait l'efface")
    func rememberedStatusFollowsLastCheck() {
        withDefaults { defaults in
            StoreManager.rememberProStatus(true, in: defaults)
            #expect(StoreManager.lastKnownProStatus(in: defaults))
            StoreManager.rememberProStatus(false, in: defaults)
            #expect(StoreManager.lastKnownProStatus(in: defaults) == false)
        }
    }

    @Test("Un statut gratuit vérifié se distingue d'un statut jamais vérifié")
    func verifiedFreeIsKnown() {
        withDefaults { defaults in
            StoreManager.rememberProStatus(false, in: defaults)
            #expect(StoreManager.hasRememberedProStatus(in: defaults))
            #expect(StoreManager.lastKnownProStatus(in: defaults) == false)
        }
    }

    // MARK: - Fériés pris en compte par les rappels

    /// Jours qui reçoivent un rappel d'arrivée sur l'horizon, tous les jours étant choisis
    /// et travaillés : seuls les fériés de `schedule` peuvent en manquer.
    private func plannedDays(_ schedule: HolidaySchedule?, from now: Date) -> Set<Date> {
        let holidays = NotificationService.upcomingHolidays(schedule, from: now, calendar: calendar)
        let settings = ReminderPlanning.Settings(
            arrival: .init(isEnabled: true, hour: 8, minute: 0),
            departure: .init(isEnabled: false, hour: 17, minute: 0),
            activeDays: Array(repeating: true, count: 7)
        )
        let reminders = ReminderPlanning.plan(
            settings: settings,
            entries: [],
            isTimerRunning: false,
            now: now,
            calendar: calendar,
            expectedHours: { _ in 8 },
            isHoliday: { holidays.contains(calendar.startOfDay(for: $0)) }
        )
        return Set(reminders.map(\.day))
    }

    @Test("Sans fériés actifs (hors Pro), aucun jour n'est sauté")
    func noScheduleMeansNoHoliday() {
        let start = day(2026, 12, 21, hour: 6)
        #expect(NotificationService.upcomingHolidays(nil, from: start, calendar: calendar).isEmpty)
        #expect(plannedDays(nil, from: start).count == ReminderPlanning.horizonDays)
    }

    @Test("Noël, dans l'horizon, est sauté ; les autres jours gardent leur rappel")
    func christmasInsideHorizonIsSkipped() {
        // Horizon du lundi 21 au dimanche 27.12.2026. Le 26 n'est pas férié dans le canton de Vaud.
        let planned = plannedDays(HolidaySchedule(region: .VD), from: day(2026, 12, 21, hour: 6))
        #expect(!planned.contains(day(2026, 12, 25)))
        #expect(planned == Set([21, 22, 23, 24, 26, 27].map { day(2026, 12, $0) }))
    }

    @Test("Au passage de l'an, les 1er et 2 janvier de l'année suivante sont sautés")
    func newYearInsideHorizonIsSkipped() {
        // Horizon du lundi 28.12.2026 au dimanche 3.1.2027.
        let planned = plannedDays(HolidaySchedule(region: .VD), from: day(2026, 12, 28, hour: 6))
        #expect(!planned.contains(day(2027, 1, 1)))
        #expect(!planned.contains(day(2027, 1, 2)))
        #expect(planned == [day(2026, 12, 28), day(2026, 12, 29), day(2026, 12, 30), day(2026, 12, 31), day(2027, 1, 3)])
    }

    @Test("Un férié désactivé redevient un jour de rappel")
    func excludedHolidayIsNotSkipped() {
        let schedule = HolidaySchedule(region: .VD, excluded: [.christmas])
        #expect(plannedDays(schedule, from: day(2026, 12, 21, hour: 6)).contains(day(2026, 12, 25)))
        #expect(!plannedDays(schedule, from: day(2026, 12, 28, hour: 6)).contains(day(2027, 1, 1)))
    }

    @Test("Le 1er mai soleurois, férié l'après-midi seulement, garde ses rappels")
    func afternoonOnlyHolidayKeepsReminders() {
        let schedule = HolidaySchedule(region: .SO)
        #expect(schedule.holidays(in: 2027).contains { $0.holiday == .labourDay && $0.isAfternoonOnly })
        #expect(plannedDays(schedule, from: day(2027, 4, 28, hour: 6)).contains(day(2027, 5, 1)))
    }
}
