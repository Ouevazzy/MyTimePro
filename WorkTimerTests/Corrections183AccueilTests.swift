import Foundation
import SwiftData
import Testing
@testable import WorkTimer

/// Corrections 1.8.3 : l'accueil et les statistiques comptent la même période.
/// L'année et le mois en cours s'arrêtent à aujourd'hui inclus, comme le solde de
/// l'accueil, de Siri, du widget et de la montre : une récupération saisie d'avance
/// ne compte pas encore.
@Suite("Corrections 1.8.3 : accueil et statistiques", .serialized)
@MainActor
struct Corrections183AccueilTests {
    private let calendar = Calendar.current

    /// Année fictive, loin des données réelles et du cache des autres tests.
    private let year = 2031

    // MARK: - Période comptée

    @Test("année passée entière, année en cours jusqu'à aujourd'hui, année future vide")
    func countedIntervalPerYear() throws {
        let now = try date(year, 12, 8, hour: 12)

        let past = try #require(StatsCalculationService.countedInterval(forYear: year - 1, now: now, calendar: calendar))
        let current = try #require(StatsCalculationService.countedInterval(forYear: year, now: now, calendar: calendar))
        let future = StatsCalculationService.countedInterval(forYear: year + 1, now: now, calendar: calendar)

        #expect(past.start == (try date(year - 1, 1, 1)))
        #expect(past.end == (try date(year, 1, 1)))
        #expect(current.start == (try date(year, 1, 1)))
        #expect(current.end == (try date(year, 12, 9)))
        #expect(future == nil)
    }

    // MARK: - Statistiques

    @Test("Statistiques : une récupération planifiée n'entre ni dans l'année ni dans son mois")
    func statsIgnoreFutureEntries() throws {
        StatsCache.shared.invalidateYear(year)
        defer { StatsCache.shared.invalidateYear(year) }
        let now = try date(year, 12, 8, hour: 12)
        let days = try fixture()
        var requested: (start: Date, end: Date)?

        let stats = StatsCalculationService.stats(for: year, now: now) { start, end in
            requested = (start, end)
            return days.filter { $0.date >= start && $0.date < end }
        }

        #expect(requested?.end == (try date(year, 12, 9)))
        #expect(stats.year.overtimeSeconds == 3_600 + 600)
        #expect(stats.year.totalHours == 9 + 8.5)
        #expect(stats.year.workDays == 2)
        let december = try #require(stats.months.first { $0.month == 12 })
        #expect(december.overtimeSeconds == 600)
        #expect(december.totalHours == 8.5)
    }

    @Test("Statistiques : une année future n'affiche rien")
    func statsFutureYearIsEmpty() throws {
        StatsCache.shared.invalidateYear(year + 1)
        defer { StatsCache.shared.invalidateYear(year + 1) }
        let now = try date(year, 12, 8, hour: 12)
        var fetched = false

        let stats = StatsCalculationService.stats(for: year + 1, now: now) { _, _ in
            fetched = true
            return []
        }

        #expect(!fetched)
        #expect(stats.year.overtimeSeconds == 0)
        let activeMonths = stats.months.filter(\.hasActivity)
        #expect(activeMonths.isEmpty)
    }

    // MARK: - Accueil

    @Test("accueil : la carte du mois en cours s'arrête à aujourd'hui, un mois passé reste entier")
    func homeMonthCardIgnoresFutureEntries() throws {
        let now = try date(year, 12, 8, hour: 12)
        let days = try fixture()

        let current = HomeTabView.periodWindows(year: year, month: 12, week: now, now: now, calendar: calendar)
        let currentMonth = WorkTimeCalculations.activePeriodStats(from: days, startDate: current.month.start, endDate: current.month.end)
        #expect(current.month.end == (try date(year, 12, 9)))
        #expect(currentMonth.overtimeSeconds == 600)
        #expect(currentMonth.totalHours == 8.5)

        let march = HomeTabView.periodWindows(year: year, month: 3, week: now, now: now, calendar: calendar)
        #expect(march.month.end == (try date(year, 4, 1)))
        // La semaine reste entière, comme les heures de la semaine de Siri et du widget.
        #expect(current.week.end > current.year.end)
        #expect(current.fetch.start <= current.year.start)
        #expect(current.fetch.end >= current.week.end)
    }

    @Test("la variation annuelle des statistiques est celle de l'accueil")
    func statsYearMatchesHomeYearChange() throws {
        StatsCache.shared.invalidateYear(year)
        defer { StatsCache.shared.invalidateYear(year) }
        let container = try makeContainer()
        let context = container.mainContext
        for day in try fixture() { context.insert(day) }
        try context.save()
        let now = try date(year, 12, 8, hour: 12)

        let windows = HomeTabView.periodWindows(year: year, month: 12, week: now, now: now, calendar: calendar)
        let fetched = try fetch(from: windows.fetch.start, to: windows.fetch.end, in: context)
        let home = WorkTimeCalculations.activePeriodStats(from: fetched, startDate: windows.year.start, endDate: windows.year.end)
        let stats = StatsCalculationService.stats(for: year, now: now) { start, end in
            (try? fetch(from: start, to: end, in: context)) ?? []
        }
        let balanceChange = try OvertimeBalance.yearChangeSeconds(year: year, in: context, now: now, calendar: calendar)

        #expect(home.overtimeSeconds == 4_200)
        #expect(stats.year.overtimeSeconds == home.overtimeSeconds)
        #expect(stats.year.totalHours == home.totalHours)
        #expect(balanceChange == home.overtimeSeconds)
    }

    // MARK: - Helpers

    /// Deux journées passées, une aujourd'hui (8 décembre) et une récupération
    /// planifiée les 22 et 23 décembre (-8 h 12 chacune).
    private func fixture() throws -> [WorkDay] {
        [
            WorkDay(date: try date(year, 3, 10), totalHours: 9, overtimeSeconds: 3_600),
            WorkDay(date: try date(year, 12, 8), totalHours: 8.5, overtimeSeconds: 600),
            WorkDay(date: try date(year, 12, 22), overtimeSeconds: -29_520, type: .compensatory),
            WorkDay(date: try date(year, 12, 23), overtimeSeconds: -29_520, type: .compensatory)
        ]
    }

    private func fetch(from start: Date, to end: Date, in context: ModelContext) throws -> [WorkDay] {
        try context.fetch(FetchDescriptor<WorkDay>(predicate: #Predicate {
            $0.date >= start && $0.date < end && !$0.isDeleted
        }))
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([WorkDay.self])
        let configuration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: true,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: configuration)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
    }
}
