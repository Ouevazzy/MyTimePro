//
//  StatsCalculationService.swift
//  WorkTimer
//
//  Logique d'agrégation des statistiques annuelles/mensuelles, extraite de StatsView.
//  L'agrégation est pure et testable ; l'orchestration du cache est isolée @MainActor.
//

import Foundation

// MARK: - Data Models

struct YearStats {
    let workDays: Int
    let vacationDays: Double
    let sickDays: Int
    let totalHours: Double
    let overtimeSeconds: Int
    var grossEarnings: Double = 0
    let totalBonus: Double

    static let empty = YearStats(workDays: 0, vacationDays: 0, sickDays: 0,
                                 totalHours: 0, overtimeSeconds: 0, totalBonus: 0)
}

struct MonthStats: Identifiable {
    var id: Int { month }
    let month: Int
    let workDays: Int
    let vacationDays: Double
    let sickDays: Int
    let totalHours: Double
    let overtimeSeconds: Int
    var grossEarnings: Double = 0
    let totalBonus: Double

    var hasActivity: Bool {
        workDays > 0 ||
        vacationDays > 0 ||
        sickDays > 0 ||
        totalHours != 0 ||
        overtimeSeconds != 0 ||
        totalBonus > 0
    }

    var monthName: String {
        Self.monthSymbols[month - 1]
    }

    private static let monthSymbols: [String] = {
        let f = DateFormatter()
        f.locale = .autoupdatingCurrent
        return f.monthSymbols.map { $0.capitalized }
    }()
}

// MARK: - Accumulator

private struct StatsAccumulator {
    var workDates: Set<Date> = []
    var vacationDays = 0.0
    var sickDays = 0
    var totalHours = 0.0
    var overtimeSeconds = 0
    var grossEarnings = 0.0
    var totalBonus = 0.0

    mutating func add(_ day: WorkDay) {
        switch day.type {
        case .work:
            workDates.insert(Calendar.current.startOfDay(for: day.date))
        case .vacation:
            vacationDays += 1.0
        case .halfDayVacation:
            vacationDays += 0.5
        case .sickLeave:
            sickDays += 1
        default:
            break
        }

        totalHours += day.totalHours
        overtimeSeconds += day.overtimeSeconds
        grossEarnings += day.grossEarnings
        totalBonus += day.bonusAmount
    }

    var yearStats: YearStats {
        YearStats(workDays: workDates.count,
                  vacationDays: vacationDays,
                  sickDays: sickDays,
                  totalHours: totalHours,
                  overtimeSeconds: overtimeSeconds,
                  grossEarnings: grossEarnings,
                  totalBonus: totalBonus)
    }

    func monthStats(month: Int) -> MonthStats {
        MonthStats(month: month,
                   workDays: workDates.count,
                   vacationDays: vacationDays,
                   sickDays: sickDays,
                   totalHours: totalHours,
                   overtimeSeconds: overtimeSeconds,
                   grossEarnings: grossEarnings,
                   totalBonus: totalBonus)
    }
}

// MARK: - Service

enum StatsCalculationService {

    /// Agrégation pure d'une année de `WorkDay` en stats annuelles + 12 mois.
    /// Les entrées supprimées sont ignorées. Aucun effet de bord.
    static func aggregate(days: [WorkDay]) -> (year: YearStats, months: [MonthStats]) {
        var yearlyAccumulator = StatsAccumulator()
        var monthlyAccumulators = Array(repeating: StatsAccumulator(), count: 12)
        let calendar = Calendar.current

        for day in days where !day.isDeleted {
            yearlyAccumulator.add(day)
            let monthIndex = calendar.component(.month, from: day.date) - 1
            if monthlyAccumulators.indices.contains(monthIndex) {
                monthlyAccumulators[monthIndex].add(day)
            }
        }

        let yearStats = yearlyAccumulator.yearStats
        let months = monthlyAccumulators.enumerated().map { index, accumulator in
            accumulator.monthStats(month: index + 1)
        }
        return (yearStats, months)
    }

    /// Période comptée d'une année [début, fin) : toute l'année pour une année passée,
    /// jusqu'à aujourd'hui inclus pour l'année en cours. Même règle que le solde de
    /// l'accueil, de Siri, du widget et de la montre (`OvertimeBalance.countedEnd`) :
    /// les entrées futures, comme une récupération planifiée, ne comptent pas encore.
    /// `nil` pour une année future : rien n'y est encore compté.
    static func countedInterval(
        forYear year: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> (start: Date, end: Date)? {
        guard let start = calendar.date(from: DateComponents(year: year)),
              let end = OvertimeBalance.countedEnd(forYear: year, now: now, calendar: calendar),
              end > start else { return nil }
        return (start, end)
    }

    /// Renvoie les stats de l'année : depuis le cache si disponible, sinon en
    /// agrégeant les jours fournis par `fetch` (qui injecte l'accès au stockage)
    /// sur la période comptée (voir `countedInterval`), puis en mettant le résultat en cache.
    @MainActor
    static func stats(
        for year: Int,
        now: Date = Date(),
        fetch: (_ start: Date, _ end: Date) -> [WorkDay]
    ) -> (year: YearStats, months: [MonthStats]) {
        if let cached = cachedStats(for: year, now: now) {
            return cached
        }

        let days = countedInterval(forYear: year, now: now).map { fetch($0.start, $0.end) } ?? []
        let result = aggregate(days: days)
        store(year: year, result: result)
        return result
    }

    // MARK: - Cache

    @MainActor
    private static func cachedStats(for year: Int, now: Date) -> (year: YearStats, months: [MonthStats])? {
        let cache = StatsCache.shared
        // La période comptée s'arrête à aujourd'hui : un résultat calculé un autre
        // jour (avant minuit) n'est plus à jour.
        guard let cachedYear = cache.getYearlyStats(for: year),
              Calendar.current.isDate(cachedYear.timestamp, inSameDayAs: now) else {
            return nil
        }

        var months: [MonthStats] = []
        for month in 1...12 {
            guard let cachedMonth = cache.getMonthlyStats(year: year, month: month) else {
                return nil
            }
            months.append(MonthStats(month: month,
                                     workDays: cachedMonth.workDays,
                                     vacationDays: cachedMonth.vacationDays,
                                     sickDays: cachedMonth.sickDays,
                                     totalHours: cachedMonth.totalHours,
                                     overtimeSeconds: cachedMonth.overtimeSeconds,
                                     grossEarnings: cachedMonth.grossEarnings,
                                     totalBonus: cachedMonth.totalBonus))
        }

        return (
            YearStats(workDays: cachedYear.workDays,
                      vacationDays: cachedYear.vacationDays,
                      sickDays: cachedYear.sickDays,
                      totalHours: cachedYear.totalHours,
                      overtimeSeconds: cachedYear.overtimeSeconds,
                      grossEarnings: cachedYear.grossEarnings,
                      totalBonus: cachedYear.totalBonus),
            months
        )
    }

    @MainActor
    private static func store(year: Int, result: (year: YearStats, months: [MonthStats])) {
        let cache = StatsCache.shared
        cache.cacheYearlyStats(year: year,
                               workDays: result.year.workDays,
                               vacationDays: result.year.vacationDays,
                               sickDays: result.year.sickDays,
                               totalHours: result.year.totalHours,
                               overtimeSeconds: result.year.overtimeSeconds,
                               grossEarnings: result.year.grossEarnings,
                               totalBonus: result.year.totalBonus)

        for month in result.months {
            cache.cacheMonthlyStats(year: year,
                                    month: month.month,
                                    workDays: month.workDays,
                                    vacationDays: month.vacationDays,
                                    sickDays: month.sickDays,
                                    totalHours: month.totalHours,
                                    overtimeSeconds: month.overtimeSeconds,
                                    grossEarnings: month.grossEarnings,
                                    totalBonus: month.totalBonus)
        }
    }
}
