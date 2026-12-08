import Foundation
import SwiftUI

// MARK: - Stats Cache
/// Cache pour les statistiques calculées afin d'éviter les recalculs répétitifs
@MainActor
@Observable
final class StatsCache {
    static let shared = StatsCache()
    
    // MARK: - Cached Data Types
    struct YearlyStatsCache {
        let year: Int
        let workDays: Int
        let vacationDays: Double
        let sickDays: Int
        let totalHours: Double
        let overtimeSeconds: Int
        var grossEarnings: Double = 0
        let totalBonus: Double
        let timestamp: Date
        
        /// Le cache est valide pendant 5 minutes.
        func isValid(at now: Date) -> Bool {
            now.timeIntervalSince(timestamp) < 300
        }
    }
    
    struct MonthlyStatsCache {
        let year: Int
        let month: Int
        let workDays: Int
        let vacationDays: Double
        let sickDays: Int
        let totalHours: Double
        let overtimeSeconds: Int
        var grossEarnings: Double = 0
        let totalBonus: Double
        let timestamp: Date

        func isValid(at now: Date) -> Bool {
            now.timeIntervalSince(timestamp) < 300
        }
    }
    
    // MARK: - Cache Storage
    private var yearlyCache: [Int: YearlyStatsCache] = [:]
    private var monthlyCache: [String: MonthlyStatsCache] = [:]
    
    var lastUpdate: Date?

    private let maxEntriesPerCache = 20

    /// Horloge des horodatages et de la validité. Remplaçable par les tests pour
    /// vérifier la règle du jour (un résultat d'avant minuit n'est plus servi).
    @ObservationIgnored var clock: () -> Date = { Date() }

    private init() {}
    
    // MARK: - Yearly Stats
    func getYearlyStats(for year: Int) -> YearlyStatsCache? {
        guard let cached = yearlyCache[year], cached.isValid(at: clock()) else {
            return nil
        }
        return cached
    }
    
    func cacheYearlyStats(
        year: Int,
        workDays: Int,
        vacationDays: Double,
        sickDays: Int,
        totalHours: Double,
        overtimeSeconds: Int,
        grossEarnings: Double = 0,
        totalBonus: Double
    ) {
        yearlyCache[year] = YearlyStatsCache(
            year: year,
            workDays: workDays,
            vacationDays: vacationDays,
            sickDays: sickDays,
            totalHours: totalHours,
            overtimeSeconds: overtimeSeconds,
            grossEarnings: grossEarnings,
            totalBonus: totalBonus,
            timestamp: clock()
        )
        lastUpdate = clock()

        if yearlyCache.count > maxEntriesPerCache {
            let sortedKeys = yearlyCache.sorted { $0.value.timestamp < $1.value.timestamp }
            for entry in sortedKeys.prefix(yearlyCache.count - maxEntriesPerCache) {
                yearlyCache.removeValue(forKey: entry.key)
            }
        }
    }
    
    // MARK: - Monthly Stats
    func getMonthlyStats(year: Int, month: Int) -> MonthlyStatsCache? {
        let key = "\(year)-\(month)"
        guard let cached = monthlyCache[key], cached.isValid(at: clock()) else {
            return nil
        }
        return cached
    }
    
    func cacheMonthlyStats(
        year: Int,
        month: Int,
        workDays: Int,
        vacationDays: Double = 0,
        sickDays: Int = 0,
        totalHours: Double,
        overtimeSeconds: Int,
        grossEarnings: Double = 0,
        totalBonus: Double
    ) {
        let key = "\(year)-\(month)"
        monthlyCache[key] = MonthlyStatsCache(
            year: year,
            month: month,
            workDays: workDays,
            vacationDays: vacationDays,
            sickDays: sickDays,
            totalHours: totalHours,
            overtimeSeconds: overtimeSeconds,
            grossEarnings: grossEarnings,
            totalBonus: totalBonus,
            timestamp: clock()
        )
        lastUpdate = clock()

        if monthlyCache.count > maxEntriesPerCache {
            let sortedKeys = monthlyCache.sorted { $0.value.timestamp < $1.value.timestamp }
            for entry in sortedKeys.prefix(monthlyCache.count - maxEntriesPerCache) {
                monthlyCache.removeValue(forKey: entry.key)
            }
        }
    }
    
    // MARK: - Cache Management
    func invalidateAll() {
        yearlyCache.removeAll()
        monthlyCache.removeAll()
        lastUpdate = nil
        AppLogger.debug("Cache invalidé", category: AppLogger.data)
    }
    
    func invalidateYear(_ year: Int) {
        yearlyCache.removeValue(forKey: year)
        
        // Invalider tous les mois de cette année
        for month in 1...12 {
            let key = "\(year)-\(month)"
            monthlyCache.removeValue(forKey: key)
        }
        lastUpdate = clock()
    }
    
    func invalidateMonth(year: Int, month: Int) {
        let key = "\(year)-\(month)"
        monthlyCache.removeValue(forKey: key)
        yearlyCache.removeValue(forKey: year) // L'annuel doit aussi être recalculé
        lastUpdate = clock()
    }
    
    // MARK: - Statistics
    var cacheInfo: (yearly: Int, monthly: Int) {
        (yearlyCache.count, monthlyCache.count)
    }
}

// MARK: - Observer for Data Changes
extension StatsCache {
    /// Appelé quand les données changent pour invalider le cache pertinent
    func onWorkDayChanged(_ workDay: WorkDay, previousDate: Date? = nil) {
        if let previousDate {
            invalidateCaches(for: previousDate)
        }

        invalidateCaches(for: workDay.date)
    }

    private func invalidateCaches(for date: Date) {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        
        invalidateMonth(year: year, month: month)
    }
    
    /// Invalide les mois des dates touchées (et donc leurs années).
    /// Utilisé par WorkDayRepository après chaque écriture ou suppression.
    func onWorkDaysChanged(on dates: [Date]) {
        let calendar = Calendar.current
        var months = Set<DateComponents>()
        for date in dates {
            months.insert(calendar.dateComponents([.year, .month], from: date))
        }
        for components in months {
            guard let year = components.year, let month = components.month else { continue }
            invalidateMonth(year: year, month: month)
        }
    }
}
