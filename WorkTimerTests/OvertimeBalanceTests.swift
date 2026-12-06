import Foundation
import SwiftData
import Testing
@testable import WorkTimer

@Suite("Solde cumulé d'heures supplémentaires", .serialized)
@MainActor
struct OvertimeBalanceTests {
    private let calendar = Calendar.current

    // MARK: - Report d'une année sur l'autre

    @Test("le solde de l'année précédente est reporté au 1er janvier")
    func balanceCarriesOverToNextYear() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try insert([
            (try date(2026, 3, 10), 3_600),
            (try date(2026, 11, 20), -1_800),
            (try date(2027, 1, 4), 900)
        ], in: context)
        let now = try date(2027, 6, 1, hour: 12)

        let endOf2026 = try OvertimeBalance.balanceSeconds(atEndOfYear: 2026, initialSeconds: 0, in: context, now: now, calendar: calendar)
        let endOf2027 = try OvertimeBalance.balanceSeconds(atEndOfYear: 2027, initialSeconds: 0, in: context, now: now, calendar: calendar)
        let change2027 = try OvertimeBalance.yearChangeSeconds(year: 2027, in: context, now: now, calendar: calendar)

        #expect(endOf2026 == 1_800)
        // Le 1er janvier ne remet pas le solde à zéro : 2026 est reporté.
        #expect(endOf2027 == 2_700)
        #expect(change2027 == 900)
        #expect(endOf2026 + change2027 == endOf2027)
    }

    @Test("au 1er janvier sans nouvelle entrée, le solde reste celui du 31 décembre")
    func balanceOnNewYearsDayKeepsPreviousYear() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try insert([(try date(2026, 12, 31), 5_400)], in: context)
        let newYearsDay = try date(2027, 1, 1, hour: 9)

        let balance = try OvertimeBalance.balanceSeconds(through: newYearsDay, initialSeconds: 0, in: context, calendar: calendar)
        let change = try OvertimeBalance.yearChangeSeconds(year: 2027, in: context, now: newYearsDay, calendar: calendar)

        #expect(balance == 5_400)
        #expect(change == 0)
    }

    // MARK: - Solde de départ

    @Test("le solde de départ s'ajoute aux entrées, y compris négatif")
    func initialBalanceIsAdded() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try insert([(try date(2026, 5, 18), 1_800)], in: context)
        let now = try date(2026, 5, 20, hour: 12)

        let initial = OvertimeBalance.initialSeconds(hours: -2.5)
        let balance = try OvertimeBalance.balanceSeconds(through: now, initialSeconds: initial, in: context, calendar: calendar)

        #expect(initial == -9_000)
        #expect(balance == -7_200)
    }

    @Test("sans aucune entrée, le solde vaut le solde de départ")
    func initialBalanceWithoutEntries() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let initial = OvertimeBalance.initialSeconds(hours: 12.5)

        let balance = try OvertimeBalance.balanceSeconds(through: try date(2026, 5, 20), initialSeconds: initial, in: context, calendar: calendar)

        #expect(balance == 45_000)
    }

    @Test("conversion du solde de départ : arrondi à la seconde, valeur non finie ignorée")
    func initialSecondsConversion() {
        #expect(OvertimeBalance.initialSeconds(hours: 0) == 0)
        #expect(OvertimeBalance.initialSeconds(hours: 1.25) == 4_500)
        #expect(OvertimeBalance.initialSeconds(hours: .nan) == 0)
        #expect(OvertimeBalance.initialSeconds(hours: .infinity) == 0)
    }

    @Test("le réglage vaut 0 par défaut et revient à 0 à la réinitialisation")
    func settingDefaultsAndReset() {
        let settings = UserSettings(store: nil)
        #expect(settings.initialOvertimeHours == 0)

        settings.initialOvertimeHours = -3.5
        #expect(settings.initialOvertimeSeconds == -12_600)

        settings.resetToDefaults()
        #expect(settings.initialOvertimeHours == 0)
        #expect(settings.initialOvertimeSeconds == 0)
    }

    // MARK: - Entrées exclues

    @Test("les entrées supprimées et futures ne comptent pas")
    func deletedAndFutureEntriesAreExcluded() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try insert([
            (try date(2026, 5, 18), 3_600),
            (try date(2026, 5, 25), 7_200)    // future par rapport à `now`
        ], in: context)
        let deleted = WorkDay(date: try date(2026, 5, 19), overtimeSeconds: 10_800)
        deleted.isDeleted = true
        context.insert(deleted)
        try context.save()
        let now = try date(2026, 5, 20, hour: 12)

        let balance = try OvertimeBalance.balanceSeconds(through: now, initialSeconds: 0, in: context, calendar: calendar)
        let yearBalance = try OvertimeBalance.balanceSeconds(atEndOfYear: 2026, initialSeconds: 0, in: context, now: now, calendar: calendar)
        let change = try OvertimeBalance.yearChangeSeconds(year: 2026, in: context, now: now, calendar: calendar)

        #expect(balance == 3_600)
        #expect(yearBalance == 3_600)
        #expect(change == 3_600)
    }

    @Test("une entrée d'aujourd'hui compte, celle de demain non")
    func todayCountsTomorrowDoesNot() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let today = try date(2026, 5, 20)
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: today))
        try insert([(today, 600), (tomorrow, 1_200)], in: context)

        let balance = try OvertimeBalance.balanceSeconds(through: try date(2026, 5, 20, hour: 7), initialSeconds: 0, in: context, calendar: calendar)

        #expect(balance == 600)
    }

    @Test("année passée : comptée jusqu'au 31 décembre ; année en cours : jusqu'à aujourd'hui inclus")
    func countedEndOfYear() throws {
        let now = try date(2026, 5, 20, hour: 12)

        let firstOf2026 = try date(2026, 1, 1)
        let endOfToday = try date(2026, 5, 21)

        let past = OvertimeBalance.countedEnd(forYear: 2025, now: now, calendar: calendar)
        let current = OvertimeBalance.countedEnd(forYear: 2026, now: now, calendar: calendar)

        #expect(past == firstOf2026)
        #expect(current == endOfToday)
    }

    // MARK: - Plusieurs entrées le même jour
    @Test("solde de départ daté : seules les entrées des jours suivants s'y ajoutent")
    func datedInitialBalanceCountsOnlyLaterEntries() throws {
        let container = try makeContainer()
        let context = container.mainContext
        // +10 h saisies avant le 30.11, déjà comprises dans le solde de l'employeur (+15 h).
        try insert([
            (try date(2026, 1, 12), 36_000),
            (try date(2026, 11, 30), 1_800),
            (try date(2026, 12, 1), 3_600)
        ], in: context)
        let now = try date(2026, 12, 6, hour: 12)
        let initial = OvertimeBalance.initialSeconds(hours: 15)
        let balanceDate = try date(2026, 11, 30)

        let balance = try OvertimeBalance.balanceSeconds(
            through: now, initialSeconds: initial, balanceDate: balanceDate, in: context, calendar: calendar
        )
        let undated = try OvertimeBalance.balanceSeconds(through: now, initialSeconds: initial, in: context, calendar: calendar)

        #expect(balance == 54_000 + 3_600)
        #expect(undated == 54_000 + 36_000 + 1_800 + 3_600)
    }

    @Test("solde de départ daté : fin d'année = solde de départ + report + variation de l'année")
    func datedInitialBalanceCarryIn() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try insert([
            (try date(2025, 6, 2), 7_200),
            (try date(2026, 3, 10), 1_800),
            (try date(2026, 9, 1), 900),
            (try date(2027, 2, 1), 600)
        ], in: context)
        let now = try date(2027, 6, 1, hour: 12)
        let balanceDate = try date(2026, 5, 31)

        // 2026 : seules les entrées après le 31.05 comptent.
        let carry2026 = try OvertimeBalance.carryInSeconds(year: 2026, balanceDate: balanceDate, in: context, now: now, calendar: calendar)
        let change2026 = try OvertimeBalance.yearChangeSeconds(year: 2026, in: context, now: now, calendar: calendar)
        let end2026 = try OvertimeBalance.balanceSeconds(
            atEndOfYear: 2026, initialSeconds: 0, balanceDate: balanceDate, in: context, now: now, calendar: calendar
        )
        #expect(end2026 == 900)
        #expect(carry2026 + change2026 == end2026)

        // 2027 : le report contient 2026 depuis la date du solde.
        let carry2027 = try OvertimeBalance.carryInSeconds(year: 2027, balanceDate: balanceDate, in: context, now: now, calendar: calendar)
        #expect(carry2027 == 900)

        // Sans date : report de toutes les années précédentes.
        let undatedCarry = try OvertimeBalance.carryInSeconds(year: 2027, in: context, now: now, calendar: calendar)
        #expect(undatedCarry == 7_200 + 1_800 + 900)
    }

    @Test("date du solde de départ : enregistrée, puis effacée par la réinitialisation")
    func initialBalanceDateSetting() {
        let settings = UserSettings(store: nil)
        #expect(settings.initialOvertimeDate == nil)

        let day = Calendar.current.startOfDay(for: Date())
        settings.initialOvertimeDate = day
        #expect(settings.initialOvertimeDate == day)

        settings.resetToDefaults()
        #expect(settings.initialOvertimeDate == nil)
    }

    @Test("plusieurs entrées le même jour : chaque solde d'entrée est additionné")
    func multipleEntriesSameDay() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = try date(2026, 5, 18)
        let morning = try #require(calendar.date(bySettingHour: 8, minute: 0, second: 0, of: day))
        let afternoon = try #require(calendar.date(bySettingHour: 13, minute: 0, second: 0, of: day))
        // Le solde du jour est porté par une seule entrée (la plus tôt), l'autre vaut 0.
        try insert([(morning, 2_700), (afternoon, 0), (day, -900)], in: context)
        let now = try date(2026, 5, 20, hour: 12)

        let balance = try OvertimeBalance.balanceSeconds(through: now, initialSeconds: 0, in: context, calendar: calendar)
        let entries = try OvertimeBalance.entriesSeconds(
            from: day,
            to: try #require(calendar.date(byAdding: .day, value: 1, to: day)),
            in: context
        )

        #expect(balance == 1_800)
        #expect(entries == 1_800)
    }

    // MARK: - Helpers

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

    /// Insère des entrées avec un solde déjà calculé, sans rapprochement.
    private func insert(_ entries: [(date: Date, overtimeSeconds: Int)], in context: ModelContext) throws {
        for entry in entries {
            context.insert(WorkDay(date: entry.date, overtimeSeconds: entry.overtimeSeconds))
        }
        try context.save()
    }
}
