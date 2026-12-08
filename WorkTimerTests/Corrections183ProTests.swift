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

    @Test("Sans vérification enregistrée, l'app démarre en gratuit")
    func unknownStatusIsFree() {
        withDefaults { defaults in
            #expect(StoreManager.lastKnownProStatus(in: defaults) == false)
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

    // MARK: - Fériés pris en compte par les rappels

    @Test("Sans fériés actifs (hors Pro), aucun jour n'est sauté")
    func noScheduleMeansNoHoliday() {
        let holidays = NotificationService.upcomingHolidays(nil, from: day(2026, 12, 21, hour: 8), calendar: calendar)
        #expect(holidays.isEmpty)
    }

    @Test("Fin décembre, les fériés des deux années de l'horizon sont sautés")
    func activeScheduleSkipsHolidays() {
        let schedule = HolidaySchedule(region: .VD)
        let holidays = NotificationService.upcomingHolidays(schedule, from: day(2026, 12, 28, hour: 8), calendar: calendar)
        #expect(holidays.contains(day(2026, 12, 25)))
        #expect(holidays.contains(day(2027, 1, 1)))
        #expect(!holidays.contains(day(2026, 12, 24)))
    }

    @Test("Un férié désactivé redevient un jour de rappel")
    func excludedHolidayIsNotSkipped() {
        let schedule = HolidaySchedule(region: .VD, excluded: [.christmas])
        let holidays = NotificationService.upcomingHolidays(schedule, from: day(2026, 12, 28, hour: 8), calendar: calendar)
        #expect(!holidays.contains(day(2026, 12, 25)))
        #expect(holidays.contains(day(2027, 1, 1)))
    }

    @Test("Le 1er mai soleurois, férié l'après-midi seulement, garde ses rappels")
    func afternoonOnlyHolidayKeepsReminders() {
        let schedule = HolidaySchedule(region: .SO)
        #expect(schedule.holidays(in: 2027).contains { $0.holiday == .labourDay && $0.isAfternoonOnly })
        let holidays = NotificationService.upcomingHolidays(schedule, from: day(2027, 4, 28, hour: 8), calendar: calendar)
        #expect(!holidays.contains(day(2027, 5, 1)))
    }
}
