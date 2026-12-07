import Foundation
import SwiftData
import Testing
@testable import WorkTimer

/// Plusieurs entrées par jour : les actions Siri ne doivent jamais écraser
/// ni changer le type d'une autre entrée du même jour.
@Suite("Siri et plusieurs entrées par jour")
@MainActor
struct SiriEntryReuseTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    @Test("L'ajout rapide d'une demi-journée de vacances garde l'entrée de travail du jour")
    func quickAddVacationKeepsExistingWorkEntry() throws {
        let container = try makeContainer()
        let context = container.mainContext
        // L'ajout rapide porte toujours sur aujourd'hui.
        let today = calendar.startOfDay(for: Date())
        let workDay = makeWorkDay(on: today, startHour: 8, endHour: 12)
        context.insert(workDay)
        try context.save()
        let originalStart = workDay.startTime
        let originalEnd = workDay.endTime
        let originalHours = workDay.totalHours

        try SiriActionProcessor(modelContext: context, calendar: calendar)
            .process(.quickAdd(type: .halfDayVacation))

        let entries = try context.fetch(FetchDescriptor<WorkDay>())
        #expect(entries.count == 2)

        let work = try #require(entries.first { $0.id == workDay.id })
        #expect(work.type == .work)
        #expect(work.startTime == originalStart)
        #expect(work.endTime == originalEnd)
        #expect(work.totalHours == originalHours)

        let vacation = try #require(entries.first { $0.id != workDay.id })
        #expect(vacation.type == .halfDayVacation)
        #expect(calendar.isDate(vacation.date, inSameDayAs: today))
        #expect(vacation.startTime == nil)
        #expect(vacation.endTime == nil)
    }

    @Test("L'ajout rapide met à jour une entrée existante du même type")
    func quickAddSameTypeReusesEntry() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let today = calendar.startOfDay(for: Date())
        let sickDay = WorkDay(date: today, type: .sickLeave)
        context.insert(sickDay)
        try context.save()

        try SiriActionProcessor(modelContext: context, calendar: calendar)
            .process(.quickAdd(type: .sickLeave))

        let entries = try context.fetch(FetchDescriptor<WorkDay>())
        #expect(entries.count == 1)
        #expect(entries.first?.id == sickDay.id)
        #expect(entries.first?.type == .sickLeave)
    }

    @Test("Le départ Siri crée une nouvelle plage si l'entrée de travail du jour est déjà complète")
    func departureWithCompleteWorkEntryCreatesNewRange() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = makeDate(year: 2026, month: 5, day: 18)
        let morning = makeWorkDay(on: day, startHour: 8, endHour: 12)
        context.insert(morning)
        try context.save()
        let originalStart = morning.startTime
        let originalEnd = morning.endTime
        let originalHours = morning.totalHours
        let departure = makeDate(year: 2026, month: 5, day: 18, hour: 17)

        try SiriActionProcessor(modelContext: context, calendar: calendar)
            .process(.updateEntry(departureTime: departure))

        let entries = try context.fetch(FetchDescriptor<WorkDay>())
        #expect(entries.count == 2)

        let existing = try #require(entries.first { $0.id == morning.id })
        #expect(existing.type == .work)
        #expect(existing.startTime == originalStart)
        #expect(existing.endTime == originalEnd)
        #expect(existing.totalHours == originalHours)

        let afternoon = try #require(entries.first { $0.id != morning.id })
        #expect(afternoon.type == .work)
        #expect(afternoon.endTime == departure)
        // La nouvelle plage commence à la fin de la précédente : pas d'heures comptées deux fois.
        #expect(afternoon.startTime == originalEnd)
    }

    @Test("La nouvelle plage Siri après une plage terminée ne redéduit pas la pause")
    func departureNewRangeHasNoBreak() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = makeDate(year: 2026, month: 5, day: 18)
        let morning = makeWorkDay(on: day, startHour: 8, endHour: 12)
        context.insert(morning)
        try context.save()
        let departure = makeDate(year: 2026, month: 5, day: 18, hour: 17)

        try SiriActionProcessor(modelContext: context, calendar: calendar)
            .process(.updateEntry(departureTime: departure))

        let entries = try context.fetch(FetchDescriptor<WorkDay>())
        let afternoon = try #require(entries.first { $0.id != morning.id })
        #expect(afternoon.breakDuration == 0)
        #expect(abs(afternoon.totalHours - 5) < 0.0001)
    }

    @Test("Le départ Siri avant la fin d'une plage terminée corrige cette plage")
    func departureInsideCompleteEntryShortensIt() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = makeDate(year: 2026, month: 5, day: 18)
        let workDay = makeWorkDay(on: day, startHour: 8, endHour: 17)
        context.insert(workDay)
        try context.save()
        let originalStart = workDay.startTime
        let departure = makeDate(year: 2026, month: 5, day: 18, hour: 16)

        try SiriActionProcessor(modelContext: context, calendar: calendar)
            .process(.updateEntry(departureTime: departure))

        let entries = try context.fetch(FetchDescriptor<WorkDay>())
        #expect(entries.count == 1)
        let corrected = try #require(entries.first)
        #expect(corrected.id == workDay.id)
        #expect(corrected.startTime == originalStart)
        #expect(corrected.endTime == departure)
        #expect(abs(corrected.totalHours - 8) < 0.0001)
    }

    @Test("Le départ Siri pile à la fin d'une plage terminée ne crée pas de doublon")
    func departureAtEndOfCompleteEntryKeepsSingleEntry() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = makeDate(year: 2026, month: 5, day: 18)
        let workDay = makeWorkDay(on: day, startHour: 8, endHour: 17)
        context.insert(workDay)
        try context.save()
        let departure = makeDate(year: 2026, month: 5, day: 18, hour: 17)

        try SiriActionProcessor(modelContext: context, calendar: calendar)
            .process(.updateEntry(departureTime: departure))

        let entries = try context.fetch(FetchDescriptor<WorkDay>())
        #expect(entries.count == 1)
        #expect(entries.first?.endTime == departure)
    }

    @Test("Un départ Siri répété juste après la fin prolonge la plage au lieu d'en créer une")
    func repeatedDepartureExtendsLatestEntry() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = makeDate(year: 2026, month: 5, day: 18)
        let workDay = makeWorkDay(on: day, startHour: 8, endHour: 17)
        context.insert(workDay)
        try context.save()
        let processor = SiriActionProcessor(modelContext: context, calendar: calendar)

        let firstDeparture = makeDate(year: 2026, month: 5, day: 18, hour: 17, minute: 20)
        try processor.process(.updateEntry(departureTime: firstDeparture))
        let secondDeparture = makeDate(year: 2026, month: 5, day: 18, hour: 17, minute: 30)
        try processor.process(.updateEntry(departureTime: secondDeparture))

        let entries = try context.fetch(FetchDescriptor<WorkDay>())
        #expect(entries.count == 1)
        let extended = try #require(entries.first)
        #expect(extended.id == workDay.id)
        #expect(extended.endTime == secondDeparture)
        #expect(abs(extended.totalHours - 9.5) < 0.0001)
    }

    @Test("Le départ Siri complète la plage de travail encore ouverte du jour")
    func departureCompletesOpenWorkEntry() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = makeDate(year: 2026, month: 5, day: 18)
        let arrival = makeDate(year: 2026, month: 5, day: 18, hour: 8)
        let openDay = WorkDay(date: day, startTime: arrival, type: .work)
        context.insert(openDay)
        try context.save()
        let departure = makeDate(year: 2026, month: 5, day: 18, hour: 17)

        try SiriActionProcessor(modelContext: context, calendar: calendar)
            .process(.updateEntry(departureTime: departure))

        let entries = try context.fetch(FetchDescriptor<WorkDay>())
        #expect(entries.count == 1)
        let completed = try #require(entries.first)
        #expect(completed.id == openDay.id)
        #expect(completed.startTime == arrival)
        #expect(completed.endTime == departure)
    }

    @Test("Le départ Siri ne transforme jamais une absence en travail")
    func departureKeepsVacationEntry() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = makeDate(year: 2026, month: 5, day: 18)
        let vacation = WorkDay(date: day, type: .halfDayVacation)
        context.insert(vacation)
        try context.save()
        let departure = makeDate(year: 2026, month: 5, day: 18, hour: 17)

        try SiriActionProcessor(modelContext: context, calendar: calendar)
            .process(.updateEntry(departureTime: departure))

        let entries = try context.fetch(FetchDescriptor<WorkDay>())
        #expect(entries.count == 2)
        let keptVacation = try #require(entries.first { $0.id == vacation.id })
        #expect(keptVacation.type == .halfDayVacation)
        #expect(keptVacation.startTime == nil)
        #expect(keptVacation.endTime == nil)

        let work = try #require(entries.first { $0.id != vacation.id })
        #expect(work.type == .work)
        #expect(work.endTime == departure)
    }

    // MARK: - Aides

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([WorkDay.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, allowsSave: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: configuration)
    }

    private func makeWorkDay(on day: Date, startHour: Int, endHour: Int) -> WorkDay {
        let workDay = WorkDay(date: day, type: .work)
        workDay.updateData(
            startTime: calendar.date(byAdding: .hour, value: startHour, to: day),
            endTime: calendar.date(byAdding: .hour, value: endHour, to: day),
            breakDuration: 0
        )
        return workDay
    }

    private func makeDate(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }
}
