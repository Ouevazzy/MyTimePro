//
//  MultiDayAbsenceTests.swift
//  WorkTimerTests
//

import Foundation
import Testing
@testable import WorkTimer

@Suite("Absence sur plusieurs jours")
struct MultiDayAbsenceTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        calendar.firstWeekday = 2
        return calendar
    }()

    private var calendar: Calendar { Self.calendar }

    private func day(_ day: Int, month: Int = 11, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func weekdays(_ date: Date) -> Double {
        calendar.isDateInWeekend(date) ? 0 : 8
    }

    private func days(
        from first: Date,
        through last: Date,
        hours: ((Date) -> Double)? = nil,
        holidays: Set<Date> = [],
        taken: Set<Date> = []
    ) -> [Date] {
        MultiDayAbsence.days(
            from: first,
            through: last,
            calendar: calendar,
            expectedHours: hours ?? weekdays,
            isHoliday: { holidays.contains($0) },
            takenDays: taken
        )
    }

    @Test("Types concernés : vacances, maladie, récupération")
    func supportedTypes() {
        #expect(MultiDayAbsence.supports(.vacation))
        #expect(MultiDayAbsence.supports(.sickLeave))
        #expect(MultiDayAbsence.supports(.compensatory))
        #expect(!MultiDayAbsence.supports(.work))
        #expect(!MultiDayAbsence.supports(.halfDayVacation))
        #expect(!MultiDayAbsence.supports(.holiday))
        #expect(!MultiDayAbsence.supports(.training))
    }

    @Test("Une semaine : les jours travaillés seulement")
    func week() {
        // Du lundi 23 au dimanche 29 novembre 2026.
        #expect(days(from: day(23), through: day(29)) == (23...27).map { day($0) })
    }

    @Test("Horaire personnalisé : le vendredi libre est sauté")
    func customSchedule() {
        let hours: (Date) -> Double = { date in
            self.calendar.component(.weekday, from: date) == 6 ? 0 : self.weekdays(date)
        }
        #expect(days(from: day(23), through: day(29), hours: hours) == (23...26).map { day($0) })
    }

    @Test("Fériés et jours déjà saisis sautés")
    func holidaysAndTaken() {
        let result = days(from: day(23), through: day(27), holidays: [day(25)], taken: [day(26)])
        #expect(result == [day(23), day(24), day(27)])
    }

    @Test("Un seul jour, ou fin avant le début")
    func singleDayAndInvertedRange() {
        #expect(days(from: day(24), through: day(24)) == [day(24)])
        #expect(days(from: day(28), through: day(28)).isEmpty) // samedi
        #expect(days(from: day(27), through: day(23)).isEmpty)
    }

    @Test("Heures dans les dates : ramenées au début du jour")
    func timeOfDay() {
        let start = day(23).addingTimeInterval(15 * 3600)
        let end = day(24).addingTimeInterval(9 * 3600)
        #expect(days(from: start, through: end) == [day(23), day(24)])
    }

    @Test("Changement d'heure : un jour par date")
    func daylightSaving() {
        // Passage à l'heure d'hiver le dimanche 25 octobre 2026.
        let result = days(from: day(19, month: 10), through: day(30, month: 10))
        #expect(result == [19, 20, 21, 22, 23, 26, 27, 28, 29, 30].map { day($0, month: 10) })
        #expect(result.allSatisfy { calendar.startOfDay(for: $0) == $0 })
    }

    @Test("Au plus 60 jours examinés")
    func maximumLength() {
        let result = days(from: day(1, month: 1), through: day(31, month: 12), hours: { _ in 8 })
        #expect(result.count == MultiDayAbsence.maximumDays)
        #expect(result.last == calendar.date(byAdding: .day, value: 59, to: day(1, month: 1)))
    }

    @Test("Dernier jour possible : 60 jours, et pas au-delà d'un an")
    func latestEndDay() {
        let today = day(6, month: 12)
        #expect(MultiDayAbsence.latestEndDay(from: day(1, month: 1, year: 2027), today: today, calendar: calendar)
                == day(1, month: 3, year: 2027))
        // Près de la limite d'un an : la période est raccourcie.
        #expect(MultiDayAbsence.latestEndDay(from: day(20, month: 11, year: 2027), today: today, calendar: calendar)
                == day(6, month: 12, year: 2027))
        // Jamais avant le jour de début.
        let beyond = day(20, month: 12, year: 2027)
        #expect(MultiDayAbsence.latestEndDay(from: beyond, today: today, calendar: calendar) == beyond)
    }
}
