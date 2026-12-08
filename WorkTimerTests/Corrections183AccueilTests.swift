import Foundation
import SwiftData
import Testing
@testable import WorkTimer

/// Corrections 1.8.3 : l'accueil et les statistiques comptent la même période.
/// Pour la période en cours, les heures et la variation du solde s'arrêtent à
/// aujourd'hui inclus, comme le solde de l'accueil, de Siri, du widget et de la
/// montre : une récupération saisie d'avance ne compte pas encore. Les jours de
/// vacances, de maladie et les primes comptent toute l'année.
@Suite("Corrections 1.8.3 : accueil et statistiques", .serialized)
@MainActor
struct Corrections183AccueilTests {
    private let calendar = Calendar.current

    /// Année fictive, loin des données réelles et du cache des autres tests.
    private let year = 2031

    // MARK: - Période des statistiques

    @Test("toute l'année est lue ; heures et solde arrêtés à aujourd'hui pour l'année en cours seulement")
    func yearPeriodPerYear() throws {
        let now = try date(year, 12, 8, hour: 12)

        let past = StatsCalculationService.yearPeriod(forYear: year - 1, now: now, calendar: calendar)
        let current = StatsCalculationService.yearPeriod(forYear: year, now: now, calendar: calendar)
        let future = StatsCalculationService.yearPeriod(forYear: year + 1, now: now, calendar: calendar)

        #expect(past.start == (try date(year - 1, 1, 1)))
        #expect(past.end == (try date(year, 1, 1)))
        #expect(past.balanceEnd == past.end)
        #expect(current.start == (try date(year, 1, 1)))
        #expect(current.end == (try date(year + 1, 1, 1)))
        #expect(current.balanceEnd == (try date(year, 12, 9)))
        #expect(future.start == (try date(year + 1, 1, 1)))
        #expect(future.end == (try date(year + 2, 1, 1)))
        #expect(future.balanceEnd == future.end)
    }

    // MARK: - Statistiques

    @Test("Statistiques : une récupération planifiée n'entre ni dans les heures ni dans le solde, les vacances prévues comptent")
    func statsIgnoreFutureEntriesInBalanceOnly() throws {
        StatsCache.shared.invalidateYear(year)
        defer { StatsCache.shared.invalidateYear(year) }
        let now = try date(year, 12, 8, hour: 12)
        let days = try fixture()
        var requested: (start: Date, end: Date)?

        let stats = StatsCalculationService.stats(for: year, now: now) { start, end in
            requested = (start, end)
            return days.filter { $0.date >= start && $0.date < end }
        }

        #expect(requested?.start == (try date(year, 1, 1)))
        #expect(requested?.end == (try date(year + 1, 1, 1)))
        #expect(stats.year.overtimeSeconds == 3_600 + 600)
        #expect(stats.year.totalHours == 9 + 8.5)
        #expect(stats.year.workDays == 2)
        // Vacances et prime prévues le 29 décembre : comptées, comme dans l'accueil,
        // le PDF et les graphiques.
        #expect(stats.year.vacationDays == 1)
        #expect(stats.year.totalBonus == 50)
        let december = try #require(stats.months.first { $0.month == 12 })
        #expect(december.overtimeSeconds == 600)
        #expect(december.totalHours == 8.5)
        #expect(december.vacationDays == 1)
        #expect(december.totalBonus == 50)
    }

    @Test("Statistiques : une journée de travail future ne compte ni comme jour travaillé ni dans les gains, sa prime oui")
    func statsFutureWorkDayKeepsOnlyBonus() throws {
        StatsCache.shared.invalidateYear(year)
        defer { StatsCache.shared.invalidateYear(year) }
        let now = try date(year, 12, 8, hour: 12)
        let past = WorkDay(date: try date(year, 12, 1), totalHours: 8, overtimeSeconds: 0)
        let future = WorkDay(date: try date(year, 12, 20), totalHours: 8, overtimeSeconds: 0, bonusAmount: 30)

        let stats = StatsCalculationService.stats(for: year, now: now) { start, end in
            [past, future].filter { $0.date >= start && $0.date < end }
        }

        #expect(stats.year.workDays == 1)
        #expect(stats.year.totalHours == 8)
        #expect(stats.year.totalBonus == 30)
        #expect(abs(stats.year.grossEarnings - (past.grossEarnings + 30)) < 0.001)
    }

    @Test("Statistiques : une année future montre ses entrées prévues")
    func statsFutureYearShowsPlannedEntries() throws {
        StatsCache.shared.invalidateYear(year + 1)
        defer { StatsCache.shared.invalidateYear(year + 1) }
        let now = try date(year, 12, 8, hour: 12)
        let planned = [
            WorkDay(date: try date(year + 1, 1, 5), type: .vacation),
            WorkDay(date: try date(year + 1, 1, 6), overtimeSeconds: -29_520, type: .compensatory)
        ]
        var requested: (start: Date, end: Date)?

        let stats = StatsCalculationService.stats(for: year + 1, now: now) { start, end in
            requested = (start, end)
            return planned.filter { $0.date >= start && $0.date < end }
        }

        #expect(requested?.start == (try date(year + 1, 1, 1)))
        #expect(requested?.end == (try date(year + 2, 1, 1)))
        #expect(stats.year.vacationDays == 1)
        #expect(stats.year.overtimeSeconds == -29_520)
        #expect(stats.months.filter(\.hasActivity).map(\.month) == [1])
    }

    @Test("Statistiques : le cache sert le même jour, plus après minuit")
    func statsCacheFollowsTheDay() throws {
        let cache = StatsCache.shared
        let originalClock = cache.clock
        cache.invalidateYear(year)
        defer {
            cache.clock = originalClock
            cache.invalidateYear(year)
        }
        let days = try fixture()
        var fetchCount = 0
        func load(at instant: Date) {
            cache.clock = { instant }
            _ = StatsCalculationService.stats(for: year, now: instant) { start, end in
                fetchCount += 1
                return days.filter { $0.date >= start && $0.date < end }
            }
        }

        // 23 h 58, puis 23 h 59 : le second appel vient du cache.
        let evening = try date(year, 12, 8, hour: 23, minute: 58)
        load(at: evening)
        load(at: evening.addingTimeInterval(60))
        #expect(fetchCount == 1)

        // 00 h 01, trois minutes plus tard (le cache de 5 min serait encore valide) :
        // c'est un autre jour, le calcul est refait.
        let afterMidnight = try date(year, 12, 9, hour: 0, minute: 1)
        load(at: afterMidnight)
        #expect(fetchCount == 2)
        load(at: afterMidnight.addingTimeInterval(60))
        #expect(fetchCount == 2)
    }

    // MARK: - Accueil : cartes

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
        #expect(current.fetch.start <= current.year.start)
        #expect(current.fetch.end >= current.week.end)
    }

    @Test("accueil : la carte de la semaine s'arrête à aujourd'hui, comme celle du mois")
    func homeWeekCardIgnoresFutureEntries() throws {
        // Lundi 22 décembre : récupération saisie les 22 et 23 décembre.
        let monday = try date(year, 12, 22, hour: 12)
        let days = try fixture()

        let windows = HomeTabView.periodWindows(year: year, month: 12, week: monday, now: monday, calendar: calendar)
        #expect(windows.week.start == (try date(year, 12, 22)))
        #expect(windows.week.end == (try date(year, 12, 23)))
        #expect(windows.week.end == windows.month.end)

        let week = WorkTimeCalculations.activePeriodStats(from: days, startDate: windows.week.start, endDate: windows.week.end)
        let month = WorkTimeCalculations.activePeriodStats(from: days, startDate: windows.month.start, endDate: windows.month.end)
        #expect(week.overtimeSeconds == -29_520)
        #expect(month.overtimeSeconds == 600 - 29_520)
    }

    @Test("accueil : une semaine à cheval sur le Nouvel An commence en décembre et s'arrête à aujourd'hui")
    func homeWeekAcrossNewYear() throws {
        // Jeudi 1er janvier : semaine du lundi 29 décembre.
        let newYear = try date(year + 1, 1, 1, hour: 12)

        let windows = HomeTabView.periodWindows(year: year + 1, month: 1, week: newYear, now: newYear, calendar: calendar)
        #expect(windows.week.start == (try date(year, 12, 29)))
        #expect(windows.week.end == (try date(year + 1, 1, 2)))
        #expect(windows.year.end == (try date(year + 1, 1, 2)))
        #expect(windows.fetch.start == windows.week.start)
    }

    // MARK: - Accueil : période affichée

    @Test("accueil : la période suit le jour du vendredi au lundi")
    func homePeriodFridayToMonday() throws {
        let friday = try date(year, 12, 12, hour: 18)
        let monday = try date(year, 12, 15, hour: 8)
        let refreshed = HomeTabView.currentPeriod(now: monday, calendar: calendar)
        #expect(HomeTabView.currentPeriod(now: friday, calendar: calendar).week == friday)

        #expect(refreshed.year == year)
        #expect(refreshed.month == 12)
        #expect(refreshed.week == monday)
        let windows = HomeTabView.periodWindows(
            year: refreshed.year, month: refreshed.month, week: refreshed.week, now: monday, calendar: calendar
        )
        #expect(windows.week.start == (try date(year, 12, 15)))
    }

    @Test("accueil : la période passe à la nouvelle année le 1er janvier")
    func homePeriodNewYear() throws {
        let newYearsEve = try date(year, 12, 31, hour: 22)
        let newYear = try date(year + 1, 1, 1, hour: 9)
        #expect(HomeTabView.currentPeriod(now: newYearsEve, calendar: calendar).year == year)
        let refreshed = HomeTabView.currentPeriod(now: newYear, calendar: calendar)

        #expect(refreshed.year == year + 1)
        #expect(refreshed.month == 1)
        #expect(refreshed.week == newYear)
    }

    // MARK: - Cohérence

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

    /// Deux journées passées dont le lundi 8 décembre, une récupération planifiée
    /// les 22 et 23 décembre (-8 h 12 chacune) et un jour de vacances avec prime le
    /// 29 décembre.
    private func fixture() throws -> [WorkDay] {
        [
            WorkDay(date: try date(year, 3, 10), totalHours: 9, overtimeSeconds: 3_600),
            WorkDay(date: try date(year, 12, 8), totalHours: 8.5, overtimeSeconds: 600),
            WorkDay(date: try date(year, 12, 22), overtimeSeconds: -29_520, type: .compensatory),
            WorkDay(date: try date(year, 12, 23), overtimeSeconds: -29_520, type: .compensatory),
            WorkDay(date: try date(year, 12, 29), type: .vacation, bonusAmount: 50)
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

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0, minute: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }
}
