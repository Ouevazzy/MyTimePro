import Foundation
import SwiftData

@MainActor
struct SiriActionProcessor {
    let modelContext: ModelContext
    var calendar: Calendar = .current

    func process(_ action: SiriShortcutsHelper.SiriAction) throws {
        let affectedDate: Date
        switch action {
        case .createEntry(let arrivalTime):
            try applyArrival(at: arrivalTime)
            affectedDate = calendar.startOfDay(for: arrivalTime)
        case .updateEntry(let departureTime):
            try applyDeparture(at: departureTime)
            affectedDate = calendar.startOfDay(for: departureTime)
        case .quickAdd(let type):
            try quickAddWorkDay(type: type)
            affectedDate = calendar.startOfDay(for: Date())
        case .openDestination, .openCalendarDate, .startTimer, .stopTimer:
            // Gérés directement par la vue (chronomètre / navigation).
            return
        }

        _ = try WorkDay.reconcileDailyOvertime(
            in: modelContext,
            for: [affectedDate],
            calendar: calendar
        )
        try modelContext.save()
        SiriSummaryCacheService(calendar: calendar).refresh(using: modelContext)
    }

    private func applyArrival(at arrivalTime: Date) throws {
        let date = calendar.startOfDay(for: arrivalTime)
        // Plusieurs entrées par jour : on ne reprend qu'une plage de travail encore ouverte,
        // jamais une absence ni une plage déjà terminée.
        let existingWorkDay = try entries(on: date).first { $0.type == .work && $0.endTime == nil }
        let workDay = existingWorkDay ?? WorkDay(date: date, type: .work)
        let isNew = existingWorkDay == nil
        let previousDate = workDay.date
        let previousType = workDay.type

        if isNew {
            modelContext.insert(workDay)
        }

        workDay.date = date
        workDay.startTime = arrivalTime

        if let endTime = workDay.endTime, endTime > arrivalTime {
            workDay.updateData(
                startTime: arrivalTime,
                endTime: endTime,
                breakDuration: min(workDay.breakDuration, endTime.timeIntervalSince(arrivalTime))
            )
        } else {
            workDay.endTime = nil
            workDay.breakDuration = UserSettings.shared.lastBreakDuration
            workDay.totalHours = 0
            workDay.overtimeSeconds = 0
            markModified(workDay)
        }

        StatsCache.shared.onWorkDayChanged(workDay, previousDate: previousDate, previousType: previousType)
    }

    /// Écart maximal entre la fin d'une plage terminée et un « Départ » pour le
    /// considérer comme une correction de cette plage (départ répété, chrono arrêté
    /// depuis la montre juste avant) plutôt que comme une nouvelle plage.
    private static let repeatedDepartureTolerance: TimeInterval = 30 * 60

    private func applyDeparture(at departureTime: Date) throws {
        let date = calendar.startOfDay(for: departureTime)
        let workEntries = try entries(on: date).filter { $0.type == .work }

        // 1. Une plage de travail ouverte (début sans fin) : on la complète.
        if let openWorkDay = workEntries.first(where: { $0.startTime != nil && $0.endTime == nil }) {
            let startTime: Date
            if let existingStartTime = openWorkDay.startTime, existingStartTime < departureTime {
                startTime = existingStartTime
            } else {
                startTime = defaultStartTime(on: date, before: departureTime)
            }
            let breakDuration = min(
                UserSettings.shared.lastBreakDuration,
                max(0, departureTime.timeIntervalSince(startTime))
            )
            finishDeparture(openWorkDay, isNew: false, startTime: startTime, endTime: departureTime, breakDuration: breakDuration)
            return
        }

        // 2. Une plage terminée qui contient le départ (départ plus tôt que prévu),
        // ou qui vient de se terminer (départ répété) : on corrige sa fin au lieu
        // de créer une plage qui chevaucherait les mêmes heures.
        if let closedWorkDay = closedWorkDayToAdjust(in: workEntries, departureTime: departureTime),
           let startTime = closedWorkDay.startTime {
            let breakDuration = min(closedWorkDay.breakDuration, departureTime.timeIntervalSince(startTime))
            finishDeparture(closedWorkDay, isNew: false, startTime: startTime, endTime: departureTime, breakDuration: breakDuration)
            return
        }

        // 3. Sinon, nouvelle plage, sans toucher aux autres entrées du jour.
        let workDay = WorkDay(date: date, type: .work)
        if let previousEnd = latestWorkEnd(in: workEntries, before: departureTime) {
            // Elle commence à la fin de la plage précédente pour ne pas compter deux fois
            // les mêmes heures, sans pause : celle du jour est déjà déduite sur la première plage.
            finishDeparture(workDay, isNew: true, startTime: previousEnd, endTime: departureTime, breakDuration: 0)
        } else {
            let startTime = defaultStartTime(on: date, before: departureTime)
            let breakDuration = min(
                UserSettings.shared.lastBreakDuration,
                max(0, departureTime.timeIntervalSince(startTime))
            )
            finishDeparture(workDay, isNew: true, startTime: startTime, endTime: departureTime, breakDuration: breakDuration)
        }
    }

    private func finishDeparture(
        _ workDay: WorkDay,
        isNew: Bool,
        startTime: Date,
        endTime: Date,
        breakDuration: TimeInterval
    ) {
        let previousDate = workDay.date
        let previousType = workDay.type

        if isNew {
            modelContext.insert(workDay)
        }

        workDay.date = calendar.startOfDay(for: endTime)
        workDay.updateData(startTime: startTime, endTime: endTime, breakDuration: breakDuration)
        StatsCache.shared.onWorkDayChanged(workDay, previousDate: previousDate, previousType: previousType)
    }

    /// Plage de travail terminée à corriger pour ce départ : celle qui le contient
    /// (début < départ <= fin), sinon la dernière terminée si elle a pris fin juste avant.
    private func closedWorkDayToAdjust(in workEntries: [WorkDay], departureTime: Date) -> WorkDay? {
        let closed = workEntries.filter { workDay in
            guard let start = workDay.startTime, let end = workDay.endTime else { return false }
            return start < departureTime && start < end
        }

        if let containing = closed
            .filter({ ($0.endTime ?? .distantPast) >= departureTime })
            .max(by: { ($0.startTime ?? .distantPast) < ($1.startTime ?? .distantPast) }) {
            return containing
        }

        guard let latest = closed.max(by: { ($0.endTime ?? .distantPast) < ($1.endTime ?? .distantPast) }),
              let latestEnd = latest.endTime,
              departureTime.timeIntervalSince(latestEnd) <= Self.repeatedDepartureTolerance
        else { return nil }
        return latest
    }

    private func quickAddWorkDay(type: WorkDayType) throws {
        let date = calendar.startOfDay(for: Date())
        // Plusieurs entrées par jour : on ne met à jour qu'une entrée du même type ;
        // sinon on en crée une nouvelle. Le type d'une entrée existante ne change jamais.
        let existingWorkDay = try entries(on: date).first { $0.type == type }
        let workDay = existingWorkDay ?? WorkDay(date: date, type: type)
        let isNew = existingWorkDay == nil
        let previousDate = workDay.date
        let previousType = workDay.type

        if isNew {
            modelContext.insert(workDay)
        }

        workDay.date = date

        if type.isWorkDay {
            let startTime = workDay.startTime
                ?? alignedTime(UserSettings.shared.lastStartTime, on: date)
                ?? defaultStartTime(on: date)
            let endTime = workDay.endTime
                ?? alignedTime(UserSettings.shared.lastEndTime, on: date)
                ?? calendar.date(byAdding: .hour, value: 9, to: startTime)
                ?? startTime
            let validEndTime = endTime > startTime
                ? endTime
                : (calendar.date(byAdding: .hour, value: 9, to: startTime) ?? endTime)

            workDay.updateData(
                startTime: startTime,
                endTime: validEndTime,
                breakDuration: min(UserSettings.shared.lastBreakDuration, validEndTime.timeIntervalSince(startTime))
            )
        } else {
            workDay.updateData(startTime: nil, endTime: nil, breakDuration: 0)
        }

        StatsCache.shared.onWorkDayChanged(workDay, previousDate: previousDate, previousType: previousType)
    }

    /// Entrées non supprimées du jour, de la plus récemment modifiée à la plus ancienne.
    private func entries(on date: Date) throws -> [WorkDay] {
        let startOfDay = calendar.startOfDay(for: date)
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? startOfDay
        let descriptor = FetchDescriptor<WorkDay>(
            predicate: #Predicate<WorkDay> { workDay in
                workDay.date >= startOfDay && workDay.date < endOfDay && !workDay.isDeleted
            },
            sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]
        )

        return try modelContext.fetch(descriptor)
    }

    /// Fin la plus tardive des plages de travail terminées du jour, si elle précède `endTime`.
    private func latestWorkEnd(in dayEntries: [WorkDay], before endTime: Date) -> Date? {
        dayEntries
            .filter { $0.type == .work }
            .compactMap(\.endTime)
            .filter { $0 < endTime }
            .max()
    }

    private func defaultStartTime(on date: Date, before endTime: Date? = nil) -> Date {
        let preferredStart = alignedTime(UserSettings.shared.lastStartTime, on: date)
            ?? calendar.date(bySettingHour: 8, minute: 0, second: 0, of: date)
            ?? date

        guard let endTime, preferredStart >= endTime else {
            return preferredStart
        }

        return calendar.date(byAdding: .hour, value: -8, to: endTime) ?? preferredStart
    }

    private func alignedTime(_ time: Date, on date: Date) -> Date? {
        let components = calendar.dateComponents([.hour, .minute, .second], from: time)
        return calendar.date(
            bySettingHour: components.hour ?? 0,
            minute: components.minute ?? 0,
            second: components.second ?? 0,
            of: date
        )
    }

    private func markModified(_ workDay: WorkDay) {
        workDay.modifiedAt = Date()
        workDay.needsSync = true
    }
}
