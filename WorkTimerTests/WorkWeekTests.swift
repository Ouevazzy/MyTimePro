//
//  WorkWeekTests.swift
//  WorkTimerTests
//
//  Calendrier de semaine unique (F57) : semaine ISO 8601 du lundi partout,
//  y compris en fin d'année (semaine 53 / semaine 1) et avec une région
//  qui commence la semaine le dimanche.
//

import Foundation
import SwiftData
import Testing
@testable import WorkTimer

@Suite("Semaine de travail ISO commune")
@MainActor
struct WorkWeekTests {
    private let calendar = Calendar.workWeek

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, in calendar: Calendar? = nil) -> Date {
        let calendar = calendar ?? self.calendar
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    /// Région nord-américaine : semaine du dimanche, une seule journée suffit pour la semaine 1.
    private var sundayFirstCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = 1
        calendar.minimumDaysInFirstWeek = 1
        return calendar
    }

    @Test("Règles ISO : lundi, quatre jours minimum, calendrier grégorien")
    func workWeekUsesISORules() {
        #expect(calendar.identifier == .gregorian)
        #expect(calendar.firstWeekday == 2)
        #expect(calendar.minimumDaysInFirstWeek == 4)
        // Calendrier, feuille d'heures : même calendrier que le reste de l'app.
        #expect(CalendarGridLayout.displayCalendar.firstWeekday == 2)
        #expect(CalendarGridLayout.displayCalendar.minimumDaysInFirstWeek == 4)
        #expect(Timesheet.calendar.firstWeekday == 2)
        #expect(Timesheet.calendar.minimumDaysInFirstWeek == 4)
    }

    @Test("Fin 2026 : semaine 53 du lundi 28 décembre au dimanche 3 janvier")
    func endOf2026IsWeek53() {
        let monday = date(2026, 12, 28)
        #expect(calendar.component(.weekOfYear, from: monday) == 53)
        #expect(calendar.component(.yearForWeekOfYear, from: monday) == 2026)

        let sunday = date(2027, 1, 3)
        #expect(calendar.component(.weekOfYear, from: sunday) == 53)
        #expect(calendar.component(.yearForWeekOfYear, from: sunday) == 2026)

        let interval = calendar.dateInterval(of: .weekOfYear, for: date(2026, 12, 31))
        #expect(interval?.start == calendar.startOfDay(for: monday))
        #expect(interval?.end == calendar.startOfDay(for: date(2027, 1, 4)))

        // Lundi 4 janvier 2027 : semaine 1 de 2027.
        let nextMonday = date(2027, 1, 4)
        #expect(calendar.component(.weekOfYear, from: nextMonday) == 1)
        #expect(calendar.component(.yearForWeekOfYear, from: nextMonday) == 2027)
    }

    @Test("Fin 2025 : le lundi 29 décembre ouvre la semaine 1 de 2026")
    func endOf2025IsWeek1Of2026() {
        let monday = date(2025, 12, 29)
        #expect(calendar.component(.weekOfYear, from: monday) == 1)
        #expect(calendar.component(.yearForWeekOfYear, from: monday) == 2026)
        #expect(calendar.component(.weekOfYear, from: date(2025, 12, 28)) == 52)
    }

    @Test("Même semaine de travail à cheval sur deux années, quelle que soit la région")
    func sameWorkWeekAcrossYears() {
        let us = sundayFirstCalendar
        // Jeudi 31 décembre 2026 et vendredi 1er janvier 2027 : même semaine 53.
        #expect(us.isDate(date(2026, 12, 31, in: us), inSameWorkWeekAs: date(2027, 1, 1, in: us)))
        // Dimanche 27 et lundi 28 décembre : semaines différentes en ISO,
        // alors que la région américaine les met dans la même semaine.
        #expect(!us.isDate(date(2026, 12, 27, in: us), inSameWorkWeekAs: date(2026, 12, 28, in: us)))
        #expect(us.isDate(date(2026, 12, 27, in: us), equalTo: date(2026, 12, 28, in: us), toGranularity: .weekOfYear))
        // Dimanche 3 et lundi 4 janvier 2027 : semaine 53, puis semaine 1.
        #expect(!calendar.isDate(date(2027, 1, 3), inSameWorkWeekAs: date(2027, 1, 4)))
    }

    @Test("Règles ISO appliquées à un calendrier fourni : fuseau conservé")
    func withWorkWeekRulesKeepsTimeZone() {
        let rules = sundayFirstCalendar.withWorkWeekRules()
        #expect(rules.firstWeekday == 2)
        #expect(rules.minimumDaysInFirstWeek == 4)
        #expect(rules.timeZone == sundayFirstCalendar.timeZone)
        #expect(rules.component(.weekOfYear, from: date(2026, 12, 28, in: rules)) == 53)
    }

    @Test("Graphique hebdomadaire : fin 2026 regroupée en semaine 53")
    func weeklyChartGroupsYearEndWeek() {
        let first = WorkDay(date: date(2026, 12, 28), type: .work)
        first.totalHours = 8
        let last = WorkDay(date: date(2027, 1, 3), type: .work)
        last.totalHours = 4
        let nextWeek = WorkDay(date: date(2027, 1, 4), type: .work)
        nextWeek.totalHours = 6

        let weekly = ChartsDataService.weeklyData(from: [first, last, nextWeek])

        #expect(weekly.map(\.weekNumber) == [53, 1])
        #expect(abs((weekly.first?.totalHours ?? 0) - 12) < 0.01)
        #expect(abs((weekly.last?.totalHours ?? 0) - 6) < 0.01)
    }

    @Test("Siri et widget : la semaine en cours part du lundi, même pour une région du dimanche")
    func siriWeekStartsOnMonday() throws {
        let schema = Schema([WorkDay.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, allowsSave: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: configuration)
        let context = container.mainContext
        let us = sundayFirstCalendar

        // Lundi 28 décembre 2026 et dimanche 3 janvier 2027 : semaine ISO 53.
        let monday = WorkDay(date: date(2026, 12, 28, hour: 0, in: us), type: .work)
        monday.totalHours = 8
        let sunday = WorkDay(date: date(2027, 1, 3, hour: 0, in: us), type: .work)
        sunday.totalHours = 3
        // Dimanche 27 décembre : semaine 52, hors de la semaine en cours.
        let previousSunday = WorkDay(date: date(2026, 12, 27, hour: 0, in: us), type: .work)
        previousSunday.totalHours = 5
        context.insert(monday)
        context.insert(sunday)
        context.insert(previousSunday)
        try context.save()

        let service = SiriSummaryCacheService(calendar: us, now: date(2027, 1, 3, in: us))
        let snapshot = try service.snapshot(using: context)

        #expect(abs(snapshot.weeklyHours - 11) < 0.01)
    }
}
