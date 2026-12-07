//
//  NotificationActionTests.swift
//  WorkTimerTests
//
//  Boutons « Pointer l'arrivée » / « Pointer le départ » des rappels :
//  aiguillage action → commande du chrono, et catégories attribuées.
//

import Testing
import Foundation
import SwiftData
import UserNotifications
@testable import WorkTimer

@Suite("Actions des notifications de rappel", .serialized)
@MainActor
struct NotificationActionTests {
    private let calendar = Calendar.current

    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        let day = calendar.date(from: DateComponents(year: 2026, month: 3, day: 11))!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([WorkDay.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, allowsSave: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: configuration)
    }

    // MARK: - Aiguillage

    @Test("Chaque bouton correspond à une commande du chrono")
    func actionIdentifiersMapToCommands() {
        #expect(ReminderNotificationAction.command(forActionIdentifier: ReminderNotificationAction.clockInAction) == .start)
        #expect(ReminderNotificationAction.command(forActionIdentifier: ReminderNotificationAction.clockOutAction) == .stop)
    }

    @Test("Toucher la notification ou la supprimer ne commande rien")
    func systemActionsAreIgnored() {
        #expect(ReminderNotificationAction.command(forActionIdentifier: UNNotificationDefaultActionIdentifier) == nil)
        #expect(ReminderNotificationAction.command(forActionIdentifier: UNNotificationDismissActionIdentifier) == nil)
        #expect(ReminderNotificationAction.command(forActionIdentifier: "inconnu") == nil)
    }

    @Test("Pointer l'arrivée puis le départ enregistre la journée, comme le widget Chrono")
    func clockInThenClockOutSavesWorkDay() throws {
        let timer = TimerManager.shared
        timer.reset()
        defer { timer.reset() }
        let container = try makeContainer()

        let started = ReminderNotificationAction.perform(
            actionIdentifier: ReminderNotificationAction.clockInAction,
            sessionStart: nil,
            timer: timer, container: container, at: at(8)
        )
        #expect(started)
        #expect(timer.startDate == at(8))

        let stopped = ReminderNotificationAction.perform(
            actionIdentifier: ReminderNotificationAction.clockOutAction,
            sessionStart: at(8),
            timer: timer, container: container, at: at(17)
        )
        #expect(stopped)
        #expect(!timer.isActive)
        let days = try container.mainContext.fetch(FetchDescriptor<WorkDay>())
        #expect(days.count == 1)
        #expect(abs((days.first?.totalHours ?? 0) - 9) < 0.01)
    }

    @Test("Un toucher sur la notification ne démarre pas le chrono")
    func defaultActionLeavesTimerUntouched() throws {
        let timer = TimerManager.shared
        timer.reset()
        defer { timer.reset() }
        let container = try makeContainer()

        let handled = ReminderNotificationAction.perform(
            actionIdentifier: UNNotificationDefaultActionIdentifier,
            sessionStart: nil,
            timer: timer, container: container, at: at(8)
        )
        #expect(!handled)
        #expect(!timer.isActive)
    }

    @Test("Un ancien rappel de départ n'arrête pas une session plus récente")
    func staleClockOutLeavesNewerSessionRunning() throws {
        let timer = TimerManager.shared
        timer.reset()
        defer { timer.reset() }
        let container = try makeContainer()
        let yesterdayStart = at(8).addingTimeInterval(-24 * 3600)

        timer.start(at: at(8))
        // Toucher 40 s après le démarrage : sans contrôle, la session serait effacée (trop courte).
        let stale = ReminderNotificationAction.perform(
            actionIdentifier: ReminderNotificationAction.clockOutAction,
            sessionStart: yesterdayStart,
            timer: timer, container: container, at: at(8).addingTimeInterval(40)
        )
        #expect(!stale)
        #expect(timer.startDate == at(8))

        // Sans session indiquée (ancienne notification), le bouton ne fait rien non plus.
        let unknown = ReminderNotificationAction.perform(
            actionIdentifier: ReminderNotificationAction.clockOutAction,
            sessionStart: nil,
            timer: timer, container: container, at: at(12)
        )
        #expect(!unknown)
        #expect(timer.isActive)
        #expect(try container.mainContext.fetch(FetchDescriptor<WorkDay>()).isEmpty)
    }

    @Test("Le début de session survit à l'aller-retour par userInfo")
    func sessionStartRoundTrip() {
        let start = at(8, 12)
        let info = ReminderNotificationAction.userInfo(sessionStart: start)
        #expect(ReminderNotificationAction.sessionStart(from: info) == start)
        #expect(ReminderNotificationAction.userInfo(sessionStart: nil).isEmpty)
        #expect(ReminderNotificationAction.sessionStart(from: [:]) == nil)
    }

    // MARK: - Catégories

    @Test("Arrivée : bouton seulement si aucun chrono ne tourne")
    func arrivalCategory() {
        let today = calendar.startOfDay(for: at(8))
        #expect(ReminderNotificationAction.categoryIdentifier(for: .arrival, day: today, today: today, isTimerRunning: false)
                == ReminderNotificationAction.arrivalCategory)
        #expect(ReminderNotificationAction.categoryIdentifier(for: .arrival, day: today, today: today, isTimerRunning: true) == nil)
    }

    @Test("Départ : bouton seulement aujourd'hui avec un chrono en cours")
    func departureCategory() {
        let today = calendar.startOfDay(for: at(8))
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        #expect(ReminderNotificationAction.categoryIdentifier(for: .departure, day: today, today: today, isTimerRunning: true)
                == ReminderNotificationAction.departureCategory)
        #expect(ReminderNotificationAction.categoryIdentifier(for: .departure, day: today, today: today, isTimerRunning: false) == nil)
        #expect(ReminderNotificationAction.categoryIdentifier(for: .departure, day: tomorrow, today: today, isTimerRunning: true) == nil)
    }

    @Test("Les boutons s'exécutent sans ouvrir l'app")
    func categoriesUseBackgroundActions() {
        let categories = ReminderNotificationAction.categories()
        let byID = Dictionary(uniqueKeysWithValues: categories.map { ($0.identifier, $0) })

        #expect(byID[ReminderNotificationAction.arrivalCategory]?.actions.map(\.identifier) == [ReminderNotificationAction.clockInAction])
        #expect(byID[ReminderNotificationAction.departureCategory]?.actions.map(\.identifier) == [ReminderNotificationAction.clockOutAction])
        // Rappel de chrono oublié : aucun bouton (l'heure du toucher serait trop tardive).
        #expect(categories.count == 2)
        for action in categories.flatMap(\.actions) {
            #expect(!action.options.contains(.foreground))
        }
    }
}
