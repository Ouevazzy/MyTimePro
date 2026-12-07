import Foundation
import SwiftData
import Testing
@testable import WorkTimer

@Suite("Point d'écriture des journées", .serialized)
@MainActor
struct WorkDayRepositoryTests {
    private let calendar = Calendar.current

    // MARK: - Enregistrement

    @Test("deux plages le même jour : la cible du jour n'est déduite qu'une fois")
    func twoRangesSameDayAreReconciledOnce() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let repository = WorkDayRepository(modelContext: context, calendar: calendar)
        let day = try workingDay()

        let morning = try makeRange(on: day, from: 8, to: 12)
        context.insert(morning)
        try repository.save(touching: [day])

        let afternoon = try makeRange(on: day, from: 13, to: 18)
        context.insert(afternoon)
        try repository.save(touching: [day])

        let saved = try entries(on: day, in: context)
        #expect(saved.count == 2)
        #expect(saved.reduce(0) { $0 + $1.overtimeSeconds } == 9 * 3_600 - target(for: day))
        // Le solde du jour est porté par une seule entrée : la plus tôt.
        #expect(afternoon.overtimeSeconds == 0)
        #expect(!context.hasChanges)
    }

    @Test("une entrée déplacée rapproche l'ancienne et la nouvelle date")
    func movedEntryReconcilesBothDates() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let repository = WorkDayRepository(modelContext: context, calendar: calendar)
        let day = try workingDay()
        let otherDay = try #require(calendar.date(byAdding: .day, value: -7, to: day))

        let morning = try makeRange(on: day, from: 8, to: 12)
        let afternoon = try makeRange(on: day, from: 13, to: 17)
        context.insert(morning)
        context.insert(afternoon)
        try repository.save(touching: [day])

        // L'entrée du matin part sur une autre date.
        let previousDate = morning.date
        morning.date = otherDay
        morning.updateData(
            startTime: try time(8, on: otherDay),
            endTime: try time(12, on: otherDay),
            breakDuration: 0
        )
        try repository.save(touching: [previousDate, morning.date])

        #expect(afternoon.overtimeSeconds == 4 * 3_600 - target(for: day))
        #expect(morning.overtimeSeconds == 4 * 3_600 - target(for: otherDay))
    }

    // MARK: - Suppression

    @Test("supprimer la plage porteuse recalcule le solde de la plage restante")
    func deletionRecalculatesBalance() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let repository = WorkDayRepository(modelContext: context, calendar: calendar)
        let day = try workingDay()

        let morning = try makeRange(on: day, from: 8, to: 12)
        let afternoon = try makeRange(on: day, from: 13, to: 18)
        context.insert(morning)
        context.insert(afternoon)
        try repository.save(touching: [day])
        #expect(afternoon.overtimeSeconds == 0)

        try repository.delete(morning)

        let remaining = try entries(on: day, in: context)
        #expect(remaining.count == 1)
        #expect(remaining.first?.overtimeSeconds == 5 * 3_600 - target(for: day))
        #expect(!context.hasChanges)
    }

    // MARK: - Notification

    @Test("enregistrer et supprimer publient .workDaysDidChange avec les dates touchées")
    func notificationIsPosted() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let repository = WorkDayRepository(modelContext: context, calendar: calendar)
        let day = try workingDay()
        let recorder = NotificationRecorder()
        defer { recorder.stop() }

        let entry = try makeRange(on: day, from: 8, to: 12)
        context.insert(entry)
        try repository.save(touching: [entry.date, entry.date])
        try repository.delete(entry)
        repository.publishChanges()

        let received = recorder.dates
        try #require(received.count == 3)
        #expect(received[0] == [day])
        #expect(received[1] == [day])
        // Sans dates : tout peut avoir changé.
        #expect(received[2] == nil)
    }

    // MARK: - Import iCloud

    @Test("deux plages reçues d'un autre appareil le même jour sont rapprochées")
    func remoteEntriesAreReconciled() throws {
        let container = try makeContainer()
        let today = calendar.startOfDay(for: Date())

        // Chaque appareil a déduit la cible du jour de sa propre plage (constat F50).
        let importContext = ModelContext(container)
        importContext.author = "NSCloudKitMirroringDelegate.import"
        importContext.insert(try makeRange(on: today, from: 8, to: 12))
        importContext.insert(try makeRange(on: today, from: 13, to: 17))
        try importContext.save()

        let recorder = NotificationRecorder()
        defer { recorder.stop() }

        let defaults = try #require(UserDefaults(suiteName: "WorkDayRepositoryTests.\(UUID().uuidString)"))
        let observer = WorkDayRemoteChangeObserver(defaults: defaults, calendar: calendar)
        observer.attachForTesting(container: container)
        observer.processPendingChanges()

        let context = container.mainContext
        let saved = try entries(on: today, in: context)
        #expect(saved.count == 2)
        #expect(saved.reduce(0) { $0 + $1.overtimeSeconds } == 8 * 3_600 - target(for: today))
        #expect(saved.filter { $0.overtimeSeconds != 0 }.count <= 1)
        #expect(recorder.dates.count == 1)
        #expect(!context.hasChanges)

        // Second passage : rien de neuf ne vient d'ailleurs, aucune boucle de publication.
        observer.processPendingChanges()
        #expect(saved.reduce(0) { $0 + $1.overtimeSeconds } == 8 * 3_600 - target(for: today))
    }

    @Test("solde reçu d'un appareil aux horaires différents : reporté sur la porteuse, jamais recalculé")
    func importedBalanceIsRedistributedNotRecalculated() throws {
        let container = try makeContainer()
        let today = calendar.startOfDay(for: Date())

        // L'autre appareil a déjà un horaire de 42 h : son solde diffère du calcul local.
        // Il est porté par la plage de l'après-midi, la porteuse locale est celle du matin.
        let importContext = ModelContext(container)
        importContext.author = "NSCloudKitMirroringDelegate.import"
        let morning = try makeRange(on: today, from: 8, to: 12)
        let afternoon = try makeRange(on: today, from: 13, to: 17)
        morning.overtimeSeconds = 0
        afternoon.overtimeSeconds = 1_234
        importContext.insert(morning)
        importContext.insert(afternoon)
        try importContext.save()

        let defaults = try #require(UserDefaults(suiteName: "WorkDayRepositoryTests.\(UUID().uuidString)"))
        let observer = WorkDayRemoteChangeObserver(defaults: defaults, calendar: calendar)
        observer.attachForTesting(container: container)
        observer.processPendingChanges()

        let saved = try entries(on: today, in: container.mainContext)
        #expect(saved.reduce(0) { $0 + $1.overtimeSeconds } == 1_234)
        #expect(saved.filter { $0.overtimeSeconds != 0 }.count == 1)
        let carrier = try #require(saved.first { $0.overtimeSeconds != 0 })
        #expect(carrier.startTime == (try time(8, on: today)))
        #expect(!container.mainContext.hasChanges)
    }

    @Test("solde reçu déjà porté par la bonne entrée : rien n'est réenregistré")
    func importedBalanceOnCarrierIsLeftUntouched() throws {
        let container = try makeContainer()
        let today = calendar.startOfDay(for: Date())

        let importContext = ModelContext(container)
        importContext.author = "NSCloudKitMirroringDelegate.import"
        let entry = try makeRange(on: today, from: 8, to: 12)
        entry.overtimeSeconds = 4_321
        importContext.insert(entry)
        try importContext.save()

        let defaults = try #require(UserDefaults(suiteName: "WorkDayRepositoryTests.\(UUID().uuidString)"))
        let observer = WorkDayRemoteChangeObserver(defaults: defaults, calendar: calendar)
        observer.attachForTesting(container: container)
        observer.processPendingChanges()

        let saved = try entries(on: today, in: container.mainContext)
        #expect(saved.map(\.overtimeSeconds) == [4_321])
    }

    // MARK: - Recalcul

    @Test("le recalcul d'une année ne touche pas les autres années")
    func yearRecalculationIsScoped() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let repository = WorkDayRepository(modelContext: context, calendar: calendar)
        let day = try workingDay()
        let lastYearDay = try #require(calendar.date(byAdding: .year, value: -1, to: day))

        let current = try makeRange(on: day, from: 8, to: 12)
        let previous = try makeRange(on: lastYearDay, from: 8, to: 12)
        context.insert(current)
        context.insert(previous)
        try context.save()
        current.overtimeSeconds = 123
        previous.overtimeSeconds = 456
        try context.save()

        let result = try repository.recalculateOvertime(year: calendar.component(.year, from: day))

        #expect(result.examinedCount == 1)
        #expect(result.updatedCount == 1)
        #expect(result.overtimeBefore == 123)
        #expect(current.overtimeSeconds == 4 * 3_600 - target(for: day))
        #expect(previous.overtimeSeconds == 456)
    }

    // MARK: - Helpers

    private func makeContainer(allowsSave: Bool = true) throws -> ModelContainer {
        let schema = Schema([WorkDay.self])
        let configuration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: true,
            allowsSave: allowsSave,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: configuration)
    }

    /// Un mercredi passé : jour travaillé avec les réglages par défaut.
    private func workingDay() throws -> Date {
        let components = DateComponents(year: 2026, month: 7, day: 15)
        return try #require(calendar.date(from: components))
    }

    private func time(_ hour: Int, on day: Date) throws -> Date {
        try #require(calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day))
    }

    private func makeRange(on day: Date, from start: Int, to end: Int) throws -> WorkDay {
        let entry = WorkDay(date: day, type: .work)
        entry.updateData(startTime: try time(start, on: day), endTime: try time(end, on: day), breakDuration: 0)
        return entry
    }

    private func target(for day: Date) -> Int {
        Int(round(UserSettings.shared.expectedDailyHours(for: day, calendar: calendar) * 3_600))
    }

    private func entries(on day: Date, in context: ModelContext) throws -> [WorkDay] {
        let start = calendar.startOfDay(for: day)
        let end = try #require(calendar.date(byAdding: .day, value: 1, to: start))
        return try context.fetch(FetchDescriptor<WorkDay>(
            predicate: #Predicate { $0.date >= start && $0.date < end && !$0.isDeleted }
        ))
    }
}

/// Enregistre les `.workDaysDidChange` reçues (publiées de façon synchrone sur le MainActor).
private final class NotificationRecorder: @unchecked Sendable {
    private(set) var dates: [[Date]?] = []
    private var token: NSObjectProtocol?

    init() {
        token = NotificationCenter.default.addObserver(
            forName: .workDaysDidChange,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            self?.dates.append(notification.userInfo?[WorkDayRepository.datesUserInfoKey] as? [Date])
        }
    }

    func stop() {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
    }
}
