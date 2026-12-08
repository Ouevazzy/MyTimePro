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

    /// `countsBalance` : faux pour une entrée postérieure à aujourd'hui dans l'année
    /// en cours. Elle compte dans les jours d'absence prévus (vacances, maladie…) et
    /// dans les primes, mais pas encore dans les jours travaillés, les heures, la
    /// variation du solde ni les gains tirés de ces heures.
    mutating func add(_ day: WorkDay, countsBalance: Bool = true) {
        switch day.type {
        case .work:
            if countsBalance {
                workDates.insert(Calendar.current.startOfDay(for: day.date))
            }
        case .vacation:
            vacationDays += 1.0
        case .halfDayVacation:
            vacationDays += 0.5
        case .sickLeave:
            sickDays += 1
        default:
            break
        }

        if countsBalance {
            totalHours += day.totalHours
            overtimeSeconds += day.overtimeSeconds
            grossEarnings += day.grossEarnings
        } else {
            // Gains = heures × taux + prime : sans les heures, seule la prime compte.
            grossEarnings += day.bonusAmount
        }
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
    /// `balanceEnd` : les heures et la variation du solde ne comptent que les entrées
    /// antérieures (`nil` : toutes) ; les autres chiffres comptent toutes les entrées.
    static func aggregate(days: [WorkDay], balanceEnd: Date? = nil) -> (year: YearStats, months: [MonthStats]) {
        var yearlyAccumulator = StatsAccumulator()
        var monthlyAccumulators = Array(repeating: StatsAccumulator(), count: 12)
        let calendar = Calendar.current

        for day in days where !day.isDeleted {
            let countsBalance = balanceEnd.map { day.date < $0 } ?? true
            yearlyAccumulator.add(day, countsBalance: countsBalance)
            let monthIndex = calendar.component(.month, from: day.date) - 1
            if monthlyAccumulators.indices.contains(monthIndex) {
                monthlyAccumulators[monthIndex].add(day, countsBalance: countsBalance)
            }
        }

        let yearStats = yearlyAccumulator.yearStats
        let months = monthlyAccumulators.enumerated().map { index, accumulator in
            accumulator.monthStats(month: index + 1)
        }
        return (yearStats, months)
    }

    /// Période d'une année dans Statistiques : toute l'année [`start`, `end`) est lue.
    /// Pour l'année en cours seulement, les heures et la variation du solde s'arrêtent
    /// à aujourd'hui inclus (`balanceEnd` = `OvertimeBalance.countedEnd`), comme le
    /// solde de l'accueil, Siri, le widget et la montre : une récupération planifiée
    /// ne compte pas encore. Années passées et futures : `balanceEnd` = fin d'année,
    /// toutes leurs entrées comptent (une année future montre ce qui y est prévu).
    static func yearPeriod(
        forYear year: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> (start: Date, end: Date, balanceEnd: Date) {
        let start = calendar.date(from: DateComponents(year: year))!
        let end = calendar.date(byAdding: .year, value: 1, to: start)!
        guard calendar.component(.year, from: now) == year,
              let countedEnd = OvertimeBalance.countedEnd(forYear: year, now: now, calendar: calendar) else {
            return (start, end, end)
        }
        return (start, end, countedEnd)
    }

    /// Renvoie les stats de l'année : depuis le cache si disponible, sinon en
    /// agrégeant les jours fournis par `fetch` (qui injecte l'accès au stockage)
    /// sur l'année entière (heures et solde arrêtés selon `yearPeriod`), puis en
    /// mettant le résultat en cache.
    @MainActor
    static func stats(
        for year: Int,
        now: Date = Date(),
        fetch: (_ start: Date, _ end: Date) -> [WorkDay]
    ) -> (year: YearStats, months: [MonthStats]) {
        if let cached = cachedStats(for: year, now: now) {
            return cached
        }

        let period = yearPeriod(forYear: year, now: now)
        let result = aggregate(days: fetch(period.start, period.end), balanceEnd: period.balanceEnd)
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
