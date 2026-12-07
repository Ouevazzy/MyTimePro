import Foundation
import Testing
@testable import WorkTimer

@Suite("Menu d'appui long du calendrier")
struct CalendarContextMenuTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    /// Heure « HH:mm » en UTC, indépendante de la région de la machine de test.
    private func timeText(_ date: Date) -> String {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
    }

    private func hoursText(_ hours: Double) -> String {
        "\(hours)h"
    }

    private func makeDate(hour: Int, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 7, day: 20, hour: hour, minute: minute))!
    }

    private func entries(for workDays: [WorkDay]) -> [CalendarDayContextMenu.Entry] {
        CalendarDayContextMenu.entries(for: workDays, timeText: timeText, hoursText: hoursText)
    }

    @Test("Chaque plage du jour a sa rubrique, de la plus tôt à la plus tardive")
    func oneEntryPerWorkDaySortedByStart() {
        let day = makeDate(hour: 0)
        let afternoon = WorkDay(date: day, startTime: makeDate(hour: 13), endTime: makeDate(hour: 17), type: .work)
        let morning = WorkDay(date: day, startTime: makeDate(hour: 8), endTime: makeDate(hour: 12, minute: 30), type: .work)

        let items = entries(for: [afternoon, morning])

        #expect(items.map(\.id) == [morning.id, afternoon.id])
        #expect(items.map(\.title) == [
            WorkDayType.work.localizedName + CalendarDayContextMenu.titleSeparator + "08:00 – 12:30",
            WorkDayType.work.localizedName + CalendarDayContextMenu.titleSeparator + "13:00 – 17:00"
        ])
    }

    @Test("Une entrée sans horaire affiche sa durée, une absence sans heures son seul type")
    func titlesWithoutTimeRange() {
        let day = makeDate(hour: 0)
        let manual = WorkDay(date: day, totalHours: 7.5, type: .work)
        let vacation = WorkDay(date: day, totalHours: 0, type: .vacation)

        #expect(CalendarDayContextMenu.title(for: manual, timeText: timeText, hoursText: hoursText)
            == WorkDayType.work.localizedName + CalendarDayContextMenu.titleSeparator + "7.5h")
        #expect(CalendarDayContextMenu.title(for: vacation, timeText: timeText, hoursText: hoursText)
            == WorkDayType.vacation.localizedName)
    }

    @Test("Une absence ne montre pas d'horaire même si des heures de début et de fin subsistent")
    func absenceIgnoresTimeRange() {
        let day = makeDate(hour: 0)
        let sick = WorkDay(
            date: day,
            startTime: makeDate(hour: 8),
            endTime: makeDate(hour: 12),
            totalHours: 0,
            type: .sickLeave
        )

        #expect(CalendarDayContextMenu.title(for: sick, timeText: timeText, hoursText: hoursText)
            == WorkDayType.sickLeave.localizedName)
    }

    @Test("Sous-menus seulement à partir de deux plages ; jour vide sans rubrique")
    func submenusOnlyForSeveralEntries() {
        #expect(CalendarDayContextMenu.usesSubmenus(entryCount: 0) == false)
        #expect(CalendarDayContextMenu.usesSubmenus(entryCount: 1) == false)
        #expect(CalendarDayContextMenu.usesSubmenus(entryCount: 2))
        #expect(entries(for: []).isEmpty)
    }
}
