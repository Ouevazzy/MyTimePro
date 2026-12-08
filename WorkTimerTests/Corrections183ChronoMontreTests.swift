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
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return calendar
    }()

    private let keys = ["cached_overtime_seconds", "cached_vacation_balance", "cached_weekly_hours", "cached_summary_date"]

    /// Exécute `body` puis remet les clés du cache telles qu'elles étaient.
    private func preservingCache(_ body: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        try body()
    }

    @Test("Le cache retient la date du calcul, pas celle de l'écriture")
    func cacheStoresComputationDate() {
        preservingCache {
            let helper = SiriShortcutsHelper.shared
            let computedAt = calendar.date(from: DateComponents(year: 2026, month: 5, day: 20, hour: 12))!
            let snapshot = SiriSummarySnapshot(overtimeSeconds: 3_600, vacationBalance: 12.5, weeklyHours: 41, computedAt: computedAt)

            helper.updateCachedData(snapshot)

            #expect(helper.cachedSummarySnapshot() == snapshot)
            #expect(helper.cachedSummarySnapshot().computedAt == computedAt)
        }
    }

    @Test("Des heures sans date de calcul ne gardent pas la date précédente")
    func undatedSnapshotClearsPreviousDate() {
        preservingCache {
            let helper = SiriShortcutsHelper.shared
            let friday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 17))!
            helper.updateCachedData(SiriSummarySnapshot(overtimeSeconds: 0, vacationBalance: 0, weeklyHours: 41, computedAt: friday))

            helper.updateCachedData(SiriSummarySnapshot(overtimeSeconds: 0, vacationBalance: 0, weeklyHours: 3))

            #expect(helper.cachedSummarySnapshot().weeklyHours == 3)
            #expect(helper.cachedSummarySnapshot().computedAt == nil)
        }
    }

    @Test("Le résumé calculé porte le moment fourni au service")
    func serviceStampsSnapshotWithItsNow() throws {
        let schema = Schema([WorkDay.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, allowsSave: true, cloudKitDatabase: .none)
        let context = ModelContext(try ModelContainer(for: schema, configurations: configuration))
        let now = calendar.date(from: DateComponents(year: 2026, month: 5, day: 20, hour: 12))!
        let service = SiriSummaryCacheService(calendar: calendar, now: now, settings: UserSettings(store: nil, now: now))

        let snapshot = try service.snapshot(using: context)

        #expect(snapshot.computedAt == now)
    }
}

@Suite("Montre — contexte envoyé par l'iPhone")
@MainActor
struct WatchSummaryPayloadTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return calendar.withWorkWeekRules()
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func payload(for snapshot: SiriSummarySnapshot, now: Date) -> [String: Any] {
        PhoneWatchConnectivity.summaryPayload(
            snapshot: snapshot,
            timer: TimerManager.shared,
            settings: UserSettings(store: nil, now: now),
            lastTimerCommandID: nil,
            currencyCode: "CHF",
            now: now
        )
    }

    @Test("Le cache du vendredi envoyé le lundi garde sa date : la montre affiche 0")
    func payloadCarriesComputationDate() throws {
        let friday = date(2026, 12, 4, 17)
        let monday = date(2026, 12, 7, 8)
        let snapshot = SiriSummarySnapshot(overtimeSeconds: 0, vacationBalance: 0, weeklyHours: 41, computedAt: friday)

        let context = payload(for: snapshot, now: monday)

        #expect(context[WatchKeys.summaryDate] as? Double == friday.timeIntervalSince1970)
        #expect(context[WatchKeys.sentAt] as? Double == monday.timeIntervalSince1970)
        // Le même contexte, relu comme le fait la montre.
        let summary = try #require(WatchWeeklySummary(context: context))
        #expect(summary == WatchWeeklySummary(hours: 41, computedAt: friday))
        #expect(calendar.currentWeekHours(summary.hours, computedAt: summary.computedAt, now: monday) == 0)
    }

    @Test("Cache sans date de calcul (version précédente) : les heures de la semaine ne sont pas envoyées")
    func undatedSnapshotOmitsWeeklyHours() throws {
        let monday = date(2026, 12, 7, 8)
        let snapshot = SiriSummarySnapshot(overtimeSeconds: 0, vacationBalance: 0, weeklyHours: 6)

        let context = payload(for: snapshot, now: monday)

        #expect(context[WatchKeys.summaryDate] == nil)
        #expect(context[WatchKeys.weeklyHours] == nil)
        // La montre garde sa propre valeur datée.
        #expect(WatchWeeklySummary(context: context) == nil)
    }
}

@Suite("Montre — lecture du résumé de la semaine")
struct WatchWeeklySummaryResolutionTests {
    private let computedAt = Date(timeIntervalSince1970: 1_796_400_000)
    private let sentAt = Date(timeIntervalSince1970: 1_796_630_400)

    @Test("La date du calcul l'emporte sur celle de l'envoi")
    func summaryDateWinsOverSentAt() {
        let summary = WatchWeeklySummary(context: [
            WatchWeeklySummary.Keys.weeklyHours: 41.0,
            WatchWeeklySummary.Keys.summaryDate: computedAt.timeIntervalSince1970,
            WatchWeeklySummary.Keys.sentAt: sentAt.timeIntervalSince1970
        ])
        #expect(summary == WatchWeeklySummary(hours: 41, computedAt: computedAt))
    }

    @Test("Sans date du calcul, la date de l'envoi est retenue")
    func sentAtIsFallback() {
        let summary = WatchWeeklySummary(context: [
            WatchWeeklySummary.Keys.weeklyHours: 41.0,
            WatchWeeklySummary.Keys.sentAt: sentAt.timeIntervalSince1970
        ])
        #expect(summary == WatchWeeklySummary(hours: 41, computedAt: sentAt))
    }

    @Test("Une date sans heures de la semaine n'est pas appliquée")
    func dateAloneIsIgnored() {
        #expect(WatchWeeklySummary(context: [
            WatchWeeklySummary.Keys.summaryDate: computedAt.timeIntervalSince1970,
            WatchWeeklySummary.Keys.sentAt: sentAt.timeIntervalSince1970
        ]) == nil)
    }

    @Test("Sans aucune date, les heures sont gardées sans date")
    func noDateAtAll() {
        let summary = WatchWeeklySummary(context: [WatchWeeklySummary.Keys.weeklyHours: 12.5])
        #expect(summary == WatchWeeklySummary(hours: 12.5, computedAt: nil))
    }
}
