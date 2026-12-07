//
//  CalendarDataLoader.swift
//  WorkTimer
//
//  Lecture SwiftData de la période visible du calendrier (lecture seule).
//

import Foundation
import SwiftData

/// Lit les journées de la période visible et les groupe par jour.
/// L'état (cache, révision, indicateur de chargement) reste dans CalendarView.
@MainActor
enum CalendarDataLoader {
    /// Journées groupées par jour et période réellement lue.
    struct LoadResult {
        let workDaysByDate: [Date: [WorkDay]]
        let interval: DateInterval?
    }

    // ✅ FetchDescriptor ciblé sur la période visible.
    static func load(
        mode currentMode: CalendarViewMode,
        displayDate currentDisplayDate: Date,
        weekDates currentWeekDates: [Date],
        calendar: Calendar,
        modelContext: ModelContext
    ) -> LoadResult {
        // ✅ Fetch ciblé avec prédicat SQL — ne charge QUE les jours de la période visible
        var relevantWorkDays: [WorkDay] = []
        var fetchedInterval: DateInterval?
        do {
            if currentMode == .month,
               let interval = calendar.dateInterval(of: .month, for: currentDisplayDate),
               // Scroll continu : précharge ±2 mois autour du mois visible
               let start = calendar.date(byAdding: .month, value: -2, to: interval.start),
               let end = calendar.date(byAdding: .month, value: 2, to: interval.end) {
                fetchedInterval = DateInterval(start: start, end: end)
                var descriptor = FetchDescriptor<WorkDay>(
                    predicate: #Predicate<WorkDay> {
                        $0.date >= start &&
                        $0.date < end &&
                        !$0.isDeleted
                    },
                    sortBy: [SortDescriptor(\.date)]
                )
                descriptor.propertiesToFetch = [
                    \.id, \.date, \.typeRawValue, \.totalHours,
                    \.overtimeSeconds, \.bonusAmount, \.note,
                    \.startTime, \.endTime, \.isDeleted, \.modifiedAt
                ]
                relevantWorkDays = try modelContext.fetch(descriptor)

            } else if currentMode == .week,
                      let firstDay = currentWeekDates.first,
                      let lastDay = currentWeekDates.last,
                      let end = calendar.date(byAdding: .day, value: 1, to: lastDay) {
                fetchedInterval = DateInterval(start: firstDay, end: end)
                var descriptor = FetchDescriptor<WorkDay>(
                    predicate: #Predicate<WorkDay> {
                        $0.date >= firstDay &&
                        $0.date < end &&
                        !$0.isDeleted
                    },
                    sortBy: [SortDescriptor(\.date)]
                )
                descriptor.propertiesToFetch = [
                    \.id, \.date, \.typeRawValue, \.totalHours,
                    \.overtimeSeconds, \.bonusAmount, \.note,
                    \.startTime, \.endTime, \.isDeleted, \.modifiedAt
                ]
                relevantWorkDays = try modelContext.fetch(descriptor)
            }
        } catch {
            AppLogger.error("Calendar fetch failed", category: AppLogger.general, error: error)
        }

        // Pré-construire le dictionnaire pour lookup O(1) au lieu de O(n) par cellule
        var lookup: [Date: [WorkDay]] = [:]
        for wd in relevantWorkDays {
            let key = calendar.startOfDay(for: wd.date)
            lookup[key, default: []].append(wd)
        }
        for key in lookup.keys {
            lookup[key]?.sort {
                ($0.startTime ?? $0.createdAt) < ($1.startTime ?? $1.createdAt)
            }
        }

        return LoadResult(workDaysByDate: lookup, interval: fetchedInterval)
    }

    /// Période minimale que le cache doit couvrir pour éviter un re-fetch.
    static func neededInterval(
        mode: CalendarViewMode,
        displayDate: Date,
        weekDates: [Date],
        calendar: Calendar
    ) -> DateInterval? {
        switch mode {
        case .year:
            return nil
        case .month:
            guard let interval = calendar.dateInterval(of: .month, for: displayDate),
                  let start = calendar.date(byAdding: .month, value: -1, to: interval.start),
                  let end = calendar.date(byAdding: .month, value: 1, to: interval.end) else {
                return nil
            }
            return DateInterval(start: start, end: end)
        case .week:
            guard let firstDay = weekDates.first,
                  let lastDay = weekDates.last,
                  let end = calendar.date(byAdding: .day, value: 1, to: lastDay) else {
                return nil
            }
            return DateInterval(start: firstDay, end: end)
        }
    }
}
