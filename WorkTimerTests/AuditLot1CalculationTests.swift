import Foundation
import SwiftData
import Testing
@testable import WorkTimer

// MARK: - F49 : absence et travail le même jour

@Suite("Audit lot 1 — solde d'un jour avec absence")
struct AuditLot1DailyBalanceTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = 2
        return calendar
    }()

    /// Cible fixe de 8 h pour que les tests ne dépendent pas des réglages.
    private let eightHours: (Date) -> Double = { _ in 8 }

    private func balance(_ entries: [WorkDay]) -> Int {
        WorkTimeCalculations.dailyOvertimeSeconds(
            from: entries,
            calendar: calendar,
            expectedDailyHours: eightHours
        )
    }

    private func makeDate() throws -> Date {
        try #require(calendar.date(from: DateComponents(year: 2026, month: 7, day: 20)))
    }

    @Test("férié + 3 h de travail : tout le travail compte en plus")
    func holidayPlusWork() throws {
        let date = try makeDate()
        let entries = [
            WorkDay(date: date, type: .holiday),
            WorkDay(date: date, totalHours: 3, type: .work)
        ]
        #expect(balance(entries) == 3 * 3_600)
    }

    @Test("vacances + 2 h de travail : tout le travail compte en plus")
    func vacationPlusWork() throws {
        let date = try makeDate()
        let entries = [
            WorkDay(date: date, type: .vacation),
            WorkDay(date: date, totalHours: 2, type: .work)
        ]
        #expect(balance(entries) == 2 * 3_600)
    }

    @Test("vacances + formation : la formation compte aussi en plus")
    func vacationPlusTraining() throws {
        let date = try makeDate()
        let entries = [
            WorkDay(date: date, type: .vacation),
            WorkDay(date: date, totalHours: 8, type: .training)
        ]
        #expect(balance(entries) == 8 * 3_600)
    }

    @Test("maladie + 4 h de travail : aucun déficit")
    func sickLeavePlusShortWork() throws {
        let date = try makeDate()
        let entries = [
            WorkDay(date: date, totalHours: 4, type: .work),
            WorkDay(date: date, type: .sickLeave)
        ]
        #expect(balance(entries) == 0)
    }

    @Test("maladie + 10 h de travail : seul l'excédent compte")
    func sickLeavePlusLongWork() throws {
        let date = try makeDate()
        let entries = [
            WorkDay(date: date, totalHours: 10, type: .work),
            WorkDay(date: date, type: .sickLeave)
        ]
        #expect(balance(entries) == 2 * 3_600)
    }

    @Test("demi-journée de vacances + 5 h de travail : comportement inchangé")
    func halfDayVacationPlusWorkUnchanged() throws {
        let date = try makeDate()
        let entries = [
            WorkDay(date: date, totalHours: 5, type: .work),
            WorkDay(date: date, type: .halfDayVacation)
        ]
        // Cible réduite de moitié : 5 h − 4 h = +1 h.
        #expect(balance(entries) == 3_600)
    }

    @Test("compensation + demi-journée de vacances : cible réduite de moitié")
    func compensatoryPlusHalfDayVacation() throws {
        let date = try makeDate()
        let entries = [
            WorkDay(date: date, type: .compensatory),
            WorkDay(date: date, type: .halfDayVacation)
        ]
        #expect(balance(entries) == -4 * 3_600)
    }

    @Test("compensation seule : toute la cible est déduite (inchangé)")
    func compensatoryAloneUnchanged() throws {
        let date = try makeDate()
        #expect(balance([WorkDay(date: date, type: .compensatory)]) == -8 * 3_600)
    }

    @Test("travail seul : solde = travaillé − cible (inchangé)")
    func workAloneUnchanged() throws {
        let date = try makeDate()
        #expect(balance([WorkDay(date: date, totalHours: 6, type: .work)]) == -2 * 3_600)
    }

    @Test("absences seules : solde nul (inchangé)")
    func absenceAloneUnchanged() throws {
        let date = try makeDate()
        for type in [WorkDayType.vacation, .holiday, .sickLeave, .halfDayVacation] {
            #expect(balance([WorkDay(date: date, type: type)]) == 0)
        }
    }

    @Test("la réconciliation place le solde du férié travaillé sur l'entrée de travail")
    func reconcileCarriesHolidayWorkBalance() throws {
        let date = try makeDate()
        let holiday = WorkDay(date: date, type: .holiday)
        let work = WorkDay(date: date, totalHours: 3, overtimeSeconds: -5 * 3_600, type: .work)

        WorkDay.reconcileDailyOvertime(
            for: [holiday, work],
            calendar: calendar,
            expectedDailyHours: eightHours
        )

        #expect(work.overtimeSeconds == 3 * 3_600)
        #expect(holiday.overtimeSeconds == 0)
    }
}

// MARK: - F90 : affichage des heures sans perte de minute

@Suite("Audit lot 1 — formatage des heures")
struct AuditLot1HoursFormattingTests {
    @Test("une durée exacte en minutes s'affiche sans perdre de minute", arguments: 0...3000)
    func exactMinutesRoundTrip(minutes: Int) {
        let hours = Double(minutes * 60) / 3600
        let expected = String(format: "%dh%02d", minutes / 60, minutes % 60)

        // Mode HH:mm de formattedHoursTruncated, sans dépendre du réglage partagé.
        #expect(WorkTimeCalculations.hoursMinutesText(hours: hours) == expected)

        let settings = UserSettings(store: nil)
        settings.useDecimalHours = false
        #expect(settings.formatHours(hours) == expected)
    }

    @Test("pas de « -0h00 » quand le négatif arrondi vaut zéro")
    func noNegativeZero() {
        #expect(WorkTimeCalculations.hoursMinutesText(totalMinutes: 0) == "0h00")
        #expect(WorkTimeCalculations.formattedTimeInterval(-20) == "0h00")
        #expect(WorkTimeCalculations.formattedTimeInterval(-5_400) == "-1h30")
        #expect(WorkTimeCalculations.hoursMinutesText(hours: -1.5) == "-1h30")
    }
}

// MARK: - F01 : recalcul sans modification inutile

@Suite("Audit lot 1 — recalcul sans marquage inutile")
@MainActor
struct AuditLot1RecalculationTests {
    private func makeDate(hour: Int, minute: Int = 0) throws -> Date {
        try #require(Calendar.current.date(
            from: DateComponents(year: 2026, month: 7, day: 20, hour: hour, minute: minute)
        ))
    }

    /// Le conteneur est renvoyé pour rester en vie pendant tout le test.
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

    @Test("calculateHours ne change pas modifiedAt si rien ne change")
    func calculateHoursKeepsModifiedAtWhenUnchanged() throws {
        let day = WorkDay(date: try makeDate(hour: 0), type: .work)
        day.startTime = try makeDate(hour: 8)
        day.endTime = try makeDate(hour: 17)
        day.breakDuration = 3_600
        day.calculateHours()
        let stamp = day.modifiedAt

        Thread.sleep(forTimeInterval: 0.01)
        day.calculateHours()

        #expect(day.modifiedAt == stamp)
        #expect(abs(day.totalHours - 8) < 0.000_1)
    }

    @Test("calculateHours date l'entrée quand les heures changent")
    func calculateHoursMarksWhenChanged() throws {
        let day = WorkDay(date: try makeDate(hour: 0), type: .work)
        day.startTime = try makeDate(hour: 8)
        day.endTime = try makeDate(hour: 17)
        day.breakDuration = 3_600
        day.calculateHours()
        let stamp = day.modifiedAt

        Thread.sleep(forTimeInterval: 0.01)
        day.endTime = try makeDate(hour: 18)
        day.calculateHours()

        #expect(day.modifiedAt > stamp)
        #expect(abs(day.totalHours - 9) < 0.000_1)
    }

    @Test("updateData date toujours l'entrée (rafraîchissement des listes)")
    func updateDataAlwaysMarks() throws {
        let day = WorkDay(date: try makeDate(hour: 0), type: .work)
        let start = try makeDate(hour: 8)
        let end = try makeDate(hour: 17)
        day.updateData(startTime: start, endTime: end, breakDuration: 3_600)
        let stamp = day.modifiedAt

        Thread.sleep(forTimeInterval: 0.01)
        day.updateData(startTime: start, endTime: end, breakDuration: 3_600)

        #expect(day.modifiedAt > stamp)
    }

    @Test("recalculateOvertime ne laisse rien en attente si aucune journée ne change")
    func recalculateWithoutChangesLeavesContextClean() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let date = try makeDate(hour: 0)
        let work = WorkDay(date: date, type: .work)
        work.updateData(startTime: try makeDate(hour: 8), endTime: try makeDate(hour: 17), breakDuration: 3_600)
        let second = WorkDay(date: date, type: .work)
        second.updateData(startTime: try makeDate(hour: 18), endTime: try makeDate(hour: 19), breakDuration: 0)
        let compensatory = WorkDay(
            date: try #require(Calendar.current.date(byAdding: .day, value: 1, to: date)),
            type: .compensatory
        )
        compensatory.calculateHours()
        context.insert(work)
        context.insert(second)
        context.insert(compensatory)
        _ = WorkDay.reconcileDailyOvertime(for: [work, second, compensatory])
        try context.save()
        let stamps = [work.modifiedAt, second.modifiedAt, compensatory.modifiedAt]

        let updated = try WorkDay.recalculateOvertime(in: context)

        #expect(updated == 0)
        #expect(!context.hasChanges)
        #expect([work.modifiedAt, second.modifiedAt, compensatory.modifiedAt] == stamps)
    }

    @Test("recalculateOvertime corrige un solde obsolète et le sauvegarde")
    func recalculateFixesStaleBalance() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let date = try makeDate(hour: 0)
        let holiday = WorkDay(date: date, type: .holiday)
        let work = WorkDay(date: date, type: .work)
        work.updateData(startTime: try makeDate(hour: 8), endTime: try makeDate(hour: 11), breakDuration: 0)
        // Ancien solde : la cible entière était déduite malgré le férié.
        work.overtimeSeconds = 3 * 3_600 - 8 * 3_600
        context.insert(holiday)
        context.insert(work)
        try context.save()

        let updated = try WorkDay.recalculateOvertime(in: context)

        #expect(updated == 1)
        #expect(work.overtimeSeconds == 3 * 3_600)
        #expect(holiday.overtimeSeconds == 0)
        #expect(!context.hasChanges)
    }
}
