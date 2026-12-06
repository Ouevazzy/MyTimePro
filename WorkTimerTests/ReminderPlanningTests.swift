import Foundation
import Testing
@testable import WorkTimer

// MARK: - Helpers

private func makeReminderCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = Locale(identifier: "en_US_POSIX")
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    calendar.firstWeekday = 2
    return calendar
}

private func makeReminderDate(
    _ year: Int, _ month: Int, _ day: Int,
    hour: Int = 0, minute: Int = 0,
    _ calendar: Calendar
) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    components.timeZone = calendar.timeZone
    return calendar.date(from: components)!
}

// MARK: - Planification pure des rappels
//
// Aucun état global : réglages, entrées, horaire et chrono sont passés en paramètres.
// Le lundi 7 décembre 2026 sert de point de départ.

@Suite("Rappels d'arrivée et de départ — planification")
struct ReminderPlanningTests {
    private let calendar = makeReminderCalendar()

    /// Lundi 7 décembre 2026, 6 h 00, avant les deux rappels.
    private var monday: Date { makeReminderDate(2026, 12, 7, hour: 6, calendar) }

    private func settings(
        arrival: Bool = true,
        departure: Bool = true,
        activeDays: [Bool] = Array(repeating: true, count: 7)
    ) -> ReminderPlanning.Settings {
        ReminderPlanning.Settings(
            arrival: .init(isEnabled: arrival, hour: 8, minute: 0),
            departure: .init(isEnabled: departure, hour: 17, minute: 30),
            activeDays: activeDays
        )
    }

    /// Horaire du lundi au vendredi, 8 h par jour.
    private func weekdaysOnly(_ date: Date) -> Double {
        UserSettings.weekdayIndex(for: date, calendar: calendar) < 5 ? 8 : 0
    }

    private func plan(
        settings: ReminderPlanning.Settings? = nil,
        entries: [ReminderPlanning.Entry] = [],
        isTimerRunning: Bool = false,
        now: Date? = nil,
        expectedHours: ((Date) -> Double)? = nil,
        holidays: Set<Date> = []
    ) -> [ReminderPlanning.Reminder] {
        ReminderPlanning.plan(
            settings: settings ?? self.settings(),
            entries: entries,
            isTimerRunning: isTimerRunning,
            now: now ?? monday,
            calendar: calendar,
            expectedHours: expectedHours ?? { _ in 8 },
            isHoliday: { holidays.contains($0) }
        )
    }

    private func reminders(
        _ kind: ReminderPlanning.Kind,
        on day: Date,
        in reminders: [ReminderPlanning.Reminder]
    ) -> [ReminderPlanning.Reminder] {
        reminders.filter { $0.kind == kind && calendar.isDate($0.day, inSameDayAs: day) }
    }

    // MARK: - Horizon

    @Test("7 jours travaillés : un rappel d'arrivée et un de départ par jour, ponctuels et uniques")
    func plansSevenDaysAhead() {
        let result = plan()

        #expect(result.count == 14)
        let days = Set(result.map { calendar.startOfDay(for: $0.day) })
        #expect(days.count == 7)
        #expect(Set(result.map(\.identifier)).count == 14)
        #expect(result.allSatisfy { $0.identifier.hasPrefix(ReminderPlanning.identifierPrefix) })

        let horizonEnd = makeReminderDate(2026, 12, 14, calendar)
        #expect(result.allSatisfy { $0.fireDate > monday && $0.fireDate < horizonEnd })
        #expect(result.map(\.fireDate) == result.map(\.fireDate).sorted())

        let first = result[0]
        #expect(first.kind == .arrival)
        #expect(first.fireDate == makeReminderDate(2026, 12, 7, hour: 8, calendar))
        #expect(first.identifier == "com.worktimer.reminder.arrival.2026-12-07")
        #expect(result[1].fireDate == makeReminderDate(2026, 12, 7, hour: 17, minute: 30, calendar))
    }

    @Test("rappels désactivés : rien n'est planifié")
    func nothingWhenDisabled() {
        #expect(plan(settings: settings(arrival: false, departure: false)).isEmpty)
    }

    @Test("seul le rappel activé est planifié")
    func onlyEnabledKind() {
        let result = plan(settings: settings(arrival: false))
        #expect(result.count == 7)
        #expect(result.allSatisfy { $0.kind == .departure })
    }

    @Test("heure déjà passée aujourd'hui : rappel ignoré, les jours suivants restent")
    func skipsPastTimes() {
        let now = makeReminderDate(2026, 12, 7, hour: 9, calendar)
        let result = plan(now: now)

        #expect(reminders(.arrival, on: now, in: result).isEmpty)
        #expect(reminders(.departure, on: now, in: result).count == 1)
        #expect(result.count == 13)
    }

    // MARK: - Week-end et jours choisis

    @Test("week-end non travaillé selon l'horaire : aucun rappel le samedi ni le dimanche")
    func skipsWeekend() {
        let result = plan(expectedHours: weekdaysOnly)

        #expect(result.count == 10)
        let saturday = makeReminderDate(2026, 12, 12, calendar)
        let sunday = makeReminderDate(2026, 12, 13, calendar)
        #expect(result.allSatisfy {
            !calendar.isDate($0.day, inSameDayAs: saturday) && !calendar.isDate($0.day, inSameDayAs: sunday)
        })
    }

    @Test("jour décoché dans les réglages des rappels : aucun rappel ce jour-là")
    func respectsReminderDays() {
        var days = Array(repeating: true, count: 7)
        days[2] = false // mercredi
        let result = plan(settings: settings(activeDays: days))

        let wednesday = makeReminderDate(2026, 12, 9, calendar)
        #expect(result.allSatisfy { !calendar.isDate($0.day, inSameDayAs: wednesday) })
        #expect(result.count == 12)
    }

    // MARK: - Absences

    @Test("vacances, maladie, férié ou récupération : aucun rappel ce jour-là")
    func skipsWholeDayAbsences() {
        let tuesday = makeReminderDate(2026, 12, 8, calendar)
        let wednesday = makeReminderDate(2026, 12, 9, calendar)
        let thursday = makeReminderDate(2026, 12, 10, calendar)
        let friday = makeReminderDate(2026, 12, 11, calendar)
        let entries = [
            ReminderPlanning.Entry(date: tuesday, type: .vacation, endTime: nil),
            ReminderPlanning.Entry(date: wednesday, type: .sickLeave, endTime: nil),
            ReminderPlanning.Entry(date: thursday, type: .holiday, endTime: nil),
            ReminderPlanning.Entry(date: friday, type: .compensatory, endTime: nil)
        ]

        let result = plan(entries: entries, expectedHours: weekdaysOnly)

        // Seul le lundi reste : arrivée et départ.
        #expect(result.count == 2)
        #expect(result.allSatisfy { calendar.isDate($0.day, inSameDayAs: monday) })
    }

    @Test("demi-journée de congé : le départ reste, l'arrivée est sautée car une entrée existe")
    func halfDayVacationKeepsDeparture() {
        let tuesday = makeReminderDate(2026, 12, 8, calendar)
        let entries = [ReminderPlanning.Entry(date: tuesday, type: .halfDayVacation, endTime: nil)]

        let result = plan(entries: entries)

        #expect(reminders(.arrival, on: tuesday, in: result).isEmpty)
        #expect(reminders(.departure, on: tuesday, in: result).count == 1)
    }

    // MARK: - Chrono et entrées du jour

    @Test("chrono en cours : pas de rappel d'arrivée aujourd'hui, le départ et les jours suivants restent")
    func timerRunningSkipsTodayArrival() {
        let result = plan(isTimerRunning: true)
        let tuesday = makeReminderDate(2026, 12, 8, calendar)

        #expect(reminders(.arrival, on: monday, in: result).isEmpty)
        #expect(reminders(.departure, on: monday, in: result).count == 1)
        #expect(reminders(.arrival, on: tuesday, in: result).count == 1)
        #expect(result.count == 13)
    }

    @Test("entrée en cours aujourd'hui : l'arrivée est sautée, le départ reste")
    func openEntrySkipsArrivalOnly() {
        let start = makeReminderDate(2026, 12, 7, hour: 5, calendar)
        let entries = [ReminderPlanning.Entry(date: calendar.startOfDay(for: start), type: .work, endTime: nil)]

        let result = plan(entries: entries)

        #expect(reminders(.arrival, on: monday, in: result).isEmpty)
        #expect(reminders(.departure, on: monday, in: result).count == 1)
    }

    @Test("entrée terminée aujourd'hui : ni arrivée ni départ")
    func finishedEntrySkipsBoth() {
        let end = makeReminderDate(2026, 12, 7, hour: 5, minute: 30, calendar)
        let entries = [ReminderPlanning.Entry(date: calendar.startOfDay(for: end), type: .work, endTime: end)]

        let result = plan(entries: entries)

        #expect(reminders(.arrival, on: monday, in: result).isEmpty)
        #expect(reminders(.departure, on: monday, in: result).isEmpty)
        #expect(result.count == 12)
    }

    @Test("plage du matin terminée et plage ouverte l'après-midi : le départ reste planifié")
    func finishedMorningAndOpenAfternoonKeepsDeparture() {
        let noon = makeReminderDate(2026, 12, 7, hour: 12, calendar)
        let now = makeReminderDate(2026, 12, 7, hour: 13, calendar)
        let entries = [
            ReminderPlanning.Entry(date: monday, type: .work, endTime: noon),
            ReminderPlanning.Entry(date: monday, type: .work, endTime: nil)
        ]

        let result = plan(entries: entries, now: now)

        #expect(reminders(.departure, on: monday, in: result).count == 1)
    }

    @Test("plage du matin terminée et chrono en cours : le départ reste planifié")
    func finishedMorningAndRunningTimerKeepsDeparture() {
        let noon = makeReminderDate(2026, 12, 7, hour: 12, calendar)
        let now = makeReminderDate(2026, 12, 7, hour: 13, calendar)
        let entries = [ReminderPlanning.Entry(date: monday, type: .work, endTime: noon)]

        let result = plan(entries: entries, isTimerRunning: true, now: now)

        #expect(reminders(.departure, on: monday, in: result).count == 1)
    }

    @Test("férié du canton sans entrée saisie : aucun rappel ce jour-là")
    func skipsCantonHolidays() {
        // Jeudi 24 et vendredi 25 décembre 2026, Noël férié.
        let now = makeReminderDate(2026, 12, 24, hour: 6, calendar)
        let christmas = makeReminderDate(2026, 12, 25, calendar)

        let result = plan(now: now, expectedHours: weekdaysOnly, holidays: [christmas])

        #expect(reminders(.arrival, on: christmas, in: result).isEmpty)
        #expect(reminders(.departure, on: christmas, in: result).isEmpty)
        #expect(reminders(.arrival, on: now, in: result).count == 1)
    }

    @Test("types d'une journée entière")
    func wholeDayTypes() {
        #expect(ReminderPlanning.coversWholeDay(.vacation))
        #expect(ReminderPlanning.coversWholeDay(.sickLeave))
        #expect(ReminderPlanning.coversWholeDay(.holiday))
        #expect(ReminderPlanning.coversWholeDay(.compensatory))
        #expect(ReminderPlanning.coversWholeDay(.training))
        #expect(!ReminderPlanning.coversWholeDay(.work))
        #expect(!ReminderPlanning.coversWholeDay(.halfDayVacation))
    }
}
