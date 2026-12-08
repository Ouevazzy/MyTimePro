import Foundation
import SwiftData

struct SiriSummarySnapshot: Equatable {
    /// Solde cumulé d'heures sup (solde de départ + toutes les entrées jusqu'à
    /// aujourd'hui inclus) : il ne repart pas à zéro au 1er janvier.
    let overtimeSeconds: Int
    let vacationBalance: Double
    let weeklyHours: Double
    /// Moment pour lequel le résumé a été calculé (`now` du service) : `weeklyHours`
    /// ne vaut que pour la semaine de cette date. `nil` s'il est inconnu (ancien cache).
    var computedAt: Date? = nil
}

@MainActor
enum SiriSummaryProvider {
    static var snapshotOverride: (() throws -> SiriSummarySnapshot)?

    static func currentSnapshot() -> SiriSummarySnapshot {
        if let snapshotOverride {
            do {
                let snapshot = try snapshotOverride()
                SiriShortcutsHelper.shared.updateCachedData(snapshot)
                return snapshot
            } catch {
                AppLogger.error("Siri summary override failed", category: AppLogger.data, error: error)
            }
        }

        do {
            let snapshot = try SiriSummaryCacheService().snapshotFromPersistentStore()
            SiriShortcutsHelper.shared.updateCachedData(snapshot)
            return snapshot
        } catch {
            AppLogger.error("Siri direct summary read failed; using cached values", category: AppLogger.data, error: error)
            return SiriShortcutsHelper.shared.cachedSummarySnapshot()
        }
    }
}

@MainActor
struct SiriSummaryCacheService {
    private static var persistentContainer: ModelContainer?

    var calendar: Calendar = .current
    var now: Date = Date()
    var settings = UserSettings.shared

    func refresh(using modelContext: ModelContext) {
        do {
            let snapshot = try snapshot(using: modelContext)
            SiriShortcutsHelper.shared.updateCachedData(snapshot)
            // ✅ Publie aussi vers le widget (no-op tant que l'App Group n'est pas configuré)
            WidgetSnapshotService.write(snapshot)
        } catch {
            AppLogger.error("Siri summary cache refresh failed", category: AppLogger.data, error: error)
        }
        // Publie aussi vers la montre (sans effet tant que la session WatchConnectivity n'est pas activée).
        PhoneWatchConnectivity.shared.pushSummary()
    }

    func snapshotFromPersistentStore() throws -> SiriSummarySnapshot {
        let container = try Self.modelContainer()
        return try snapshot(using: container.mainContext)
    }

    func snapshot(using modelContext: ModelContext) throws -> SiriSummarySnapshot {
        let currentYear = calendar.component(.year, from: now)
        // Semaine ISO du lundi (fuseau du calendrier fourni), comme l'app et le widget.
        let weekCalendar = calendar.withWorkWeekRules()
        let weekComponents = weekCalendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
        let weekInterval = try dateInterval(for: weekComponents, adding: .day, value: 7, calendar: weekCalendar)
        let workDays = try fetchWorkDays(from: weekInterval.start, to: weekInterval.end, using: modelContext)

        // Solde cumulé jusqu'à aujourd'hui inclus (entrées futures ignorées), comme
        // la carte principale de l'accueil. Repris par Siri, le widget et la montre.
        let overtimeBalance = try OvertimeBalance.balanceSeconds(
            through: now,
            initialSeconds: settings.initialOvertimeSeconds,
            balanceDate: settings.initialOvertimeDate,
            in: modelContext,
            calendar: calendar
        )
        // Semaine arrêtée à la fin d'aujourd'hui, comme la carte « Cette semaine » de
        // l'accueil : une journée saisie d'avance ne compte pas encore.
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? weekInterval.end
        let countedWeekEnd = max(weekInterval.start, min(weekInterval.end, endOfToday))
        let weekStats = WorkTimeCalculations.activePeriodStats(
            from: workDays.filter { $0.date < countedWeekEnd },
            startDate: weekInterval.start,
            endDate: countedWeekEnd
        )
        let vacationBalance = try currentVacationBalance(currentYear: currentYear, using: modelContext)

        return SiriSummarySnapshot(
            overtimeSeconds: overtimeBalance,
            vacationBalance: vacationBalance,
            weeklyHours: weekStats.totalHours,
            computedAt: now
        )
    }

    private func currentVacationBalance(currentYear: Int, using modelContext: ModelContext) throws -> Double {
        let startYear = calendar.component(.year, from: settings.vacationStartDate)
        let lowerBoundYear = min(startYear, currentYear)
        let startDate = calendar.date(from: DateComponents(year: lowerBoundYear)) ?? Date.distantPast
        let endDate = calendar.date(byAdding: .year, value: 1, to: calendar.date(from: DateComponents(year: currentYear)) ?? now) ?? Date.distantFuture
        let vacation = WorkDayType.vacation.rawValue
        let halfDayVacation = WorkDayType.halfDayVacation.rawValue

        var descriptor = FetchDescriptor<WorkDay>(
            predicate: #Predicate<WorkDay> { day in
                day.date >= startDate &&
                day.date < endDate &&
                !day.isDeleted &&
                (day.typeRawValue == vacation || day.typeRawValue == halfDayVacation)
            },
            sortBy: [SortDescriptor(\.date, order: .forward)]
        )
        descriptor.propertiesToFetch = [\.date, \.typeRawValue, \.isDeleted]

        let vacationDays = try modelContext.fetch(descriptor)
        return VacationCalculations.remainingStats(
            for: currentYear,
            workDays: vacationDays,
            annualEntitlement: Double(settings.annualVacationDays)
        ).remaining
    }

    private func fetchWorkDays(from startDate: Date, to endDate: Date, using modelContext: ModelContext) throws -> [WorkDay] {
        var descriptor = FetchDescriptor<WorkDay>(
            predicate: #Predicate<WorkDay> { day in
                day.date >= startDate &&
                day.date < endDate &&
                !day.isDeleted
            }
        )
        descriptor.propertiesToFetch = [
            \.date, \.typeRawValue, \.totalHours,
            \.overtimeSeconds, \.isDeleted
        ]
        return try modelContext.fetch(descriptor)
    }

    private func dateInterval(
        for components: DateComponents,
        adding component: Calendar.Component,
        value: Int = 1,
        calendar: Calendar
    ) throws -> (start: Date, end: Date) {
        guard let start = calendar.date(from: components),
              let end = calendar.date(byAdding: component, value: value, to: start) else {
            throw SiriSummaryCacheError.invalidDateInterval
        }

        return (start, end)
    }

    private static func modelContainer() throws -> ModelContainer {
        // Réutilise d'abord le conteneur de l'app : un second conteneur CloudKit sur la même base
        // dans le même processus n'est pas pris en charge.
        if let appContainer = AppModelContainer.shared {
            return appContainer
        }

        // Repli : l'intention tourne sans que l'app ait créé son conteneur.
        if let persistentContainer {
            return persistentContainer
        }

        do {
            let container = try makeModelContainer(cloudKitEnabled: defaultCloudKitEnabled)
            persistentContainer = container
            return container
        } catch {
            AppLogger.error("Siri persistent ModelContainer failed", category: AppLogger.data, error: error)
            let fallback = try makeModelContainer(cloudKitEnabled: false)
            persistentContainer = fallback
            return fallback
        }
    }

    private static var defaultCloudKitEnabled: Bool {
        #if DEBUG
        false
        #else
        true
        #endif
    }

    private static func makeModelContainer(cloudKitEnabled: Bool) throws -> ModelContainer {
        let schema = Schema([WorkDay.self])
        let configuration: ModelConfiguration

        if cloudKitEnabled {
            configuration = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: false,
                allowsSave: true,
                cloudKitDatabase: .private("iCloud.jordan-payez.MyTimePro")
            )
        } else {
            configuration = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: false,
                allowsSave: true,
                cloudKitDatabase: .none
            )
        }

        return try ModelContainer(
            for: schema,
            migrationPlan: WorkDayMigrationPlan.self,
            configurations: configuration
        )
    }
}

private enum SiriSummaryCacheError: Error {
    case invalidDateInterval
}
