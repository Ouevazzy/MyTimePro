//
//  Corrections183ChronoMontreTests.swift
//  WorkTimerTests
//
//  Corrections 1.8.3 : « Tout effacer » arrête aussi le chrono en cours, et la
//  montre n'affiche plus le lundi les heures de la semaine passée.
//

import Foundation
import SwiftData
import Testing
@testable import WorkTimer

@Suite("« Tout effacer » — chrono et commandes Siri", .serialized)
@MainActor
struct EraseAllDataTimerTests {
    private func makeContext() throws -> ModelContext {
        let schema = Schema([WorkDay.self])
        let configuration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: true,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        return ModelContext(try ModelContainer(for: schema, configurations: configuration))
    }

    @Test("Le chrono en cours est arrêté et ne recrée pas de journée au départ")
    func runningTimerIsReset() throws {
        let context = try makeContext()
        let settings = UserSettings(store: nil)
        let timer = TimerManager.shared
        let suiteName = "Corrections183ChronoMontreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        timer.reset()
        defer {
            timer.reset()
            defaults.removePersistentDomain(forName: suiteName)
        }

        let calendar = Calendar.current
        let day = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10))!
        context.insert(WorkDay(date: day, type: .work))
        try context.save()
        settings.weeklyHours = 30

        // Chrono lancé à 8 h, « Tout effacer » à 10 h.
        let start = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: day)!
        timer.start(at: start)
        PendingSiriAction.startTimer.record(start.timeIntervalSince1970, in: defaults)

        try SettingsView.eraseAllData(in: context, settings: settings, timer: timer, pendingSiriActions: defaults)

        #expect(try context.fetch(FetchDescriptor<WorkDay>()).isEmpty)
        #expect(settings.weeklyHours == UserSettings(store: nil).weeklyHours)
        #expect(!timer.isActive)
        #expect(timer.state == .idle)
        #expect(SharedTimerState.read().startDate == nil)
        #expect(!PendingSiriAction.startTimer.consume(in: defaults))

        // Départ à 17 h : rien ne tourne, la base vidée reste vide.
        let outcome = timer.stopAndSave(in: context, at: start.addingTimeInterval(9 * 3600))
        #expect(outcome.result == .notRunning)
        #expect(try context.fetch(FetchDescriptor<WorkDay>()).isEmpty)
    }
}

@Suite("Montre — heures de la semaine en cours")
struct WatchWeeklyHoursFreshnessTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return calendar.withWorkWeekRules()
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test("Le résumé du vendredi vaut encore le dimanche soir")
    func sameWeekKeepsHours() {
        let friday = date(2026, 12, 4, 17)
        #expect(calendar.currentWeekHours(41, computedAt: friday, now: date(2026, 12, 6, 23, 59)) == 41)
    }

    @Test("Le lundi, la semaine repart de zéro")
    func nextWeekShowsZero() {
        let friday = date(2026, 12, 4, 17)
        #expect(calendar.currentWeekHours(41, computedAt: friday, now: date(2026, 12, 7, 0, 0)) == 0)
        #expect(calendar.currentWeekHours(41, computedAt: friday, now: date(2026, 12, 7, 8)) == 0)
    }

    @Test("Une semaine à cheval sur deux années reste la même semaine")
    func weekAcrossNewYearKeepsHours() {
        // Lundi 28 décembre 2026 – dimanche 3 janvier 2027.
        let tuesday = date(2026, 12, 29, 17)
        #expect(calendar.currentWeekHours(16, computedAt: tuesday, now: date(2027, 1, 2, 10)) == 16)
        #expect(calendar.currentWeekHours(16, computedAt: tuesday, now: date(2027, 1, 4, 10)) == 0)
    }

    @Test("Sans date de calcul, la valeur reçue est gardée")
    func missingDateKeepsHours() {
        #expect(calendar.currentWeekHours(12.5, computedAt: nil, now: date(2026, 12, 7, 8)) == 12.5)
    }
}

@Suite("Résumé en cache — date du calcul", .serialized)
@MainActor
struct CachedSummaryDateTests {
    @Test("Le cache retient le moment du calcul envoyé à la montre")
    func cacheStoresComputationDate() throws {
        let helper = SiriShortcutsHelper.shared
        let defaults = UserDefaults.standard
        let keys = ["cached_overtime_seconds", "cached_vacation_balance", "cached_weekly_hours", "cached_summary_date"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }

        let before = Date()
        helper.updateCachedData(SiriSummarySnapshot(overtimeSeconds: 0, vacationBalance: 0, weeklyHours: 41))
        let stored = try #require(helper.cachedSummaryDate())

        #expect(stored.timeIntervalSince(before) >= -1)
        #expect(stored.timeIntervalSinceNow <= 1)
        #expect(helper.cachedSummarySnapshot().weeklyHours == 41)
    }
}
