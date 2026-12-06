//
//  WatchDeliveryTests.swift
//  WorkTimerTests
//
//  Montre → iPhone : un message direct (sendMessage) suit le même traitement
//  qu'un transferUserInfo, et un envoi livré par les deux voies n'est
//  appliqué qu'une fois.
//

import Testing
import Foundation
import SwiftData
@testable import WorkTimer

@Suite("Montre → iPhone — message direct et doublons", .serialized)
@MainActor
struct WatchDeliveryTests {
    private let calendar = Calendar.current
    private let bridge = PhoneWatchConnectivity.shared

    private func makeContext() throws -> ModelContext {
        let schema = Schema([WorkDay.self])
        let configuration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: true,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        return ModelContext(try ModelContainer(for: schema, configurations: configuration))
    }

    private var day: Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: 10))!
    }

    private func at(_ hour: Int) -> Date {
        calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
    }

    private func createDayMessage(id: String) -> [String: Any] {
        [
            "submissionID": id,
            WatchKeys.command: "createDay",
            WatchKeys.type: WorkDayType.work.rawValue,
            WatchKeys.date: day.timeIntervalSince1970,
            WatchKeys.start: at(8).timeIntervalSince1970,
            WatchKeys.end: at(17).timeIntervalSince1970,
            WatchKeys.breakSeconds: 3600.0
        ]
    }

    private func timerMessage(_ command: String, id: String, start: Date, end: Date) -> [String: Any] {
        [
            WatchKeys.command: command,
            "timerCommandID": id,
            WatchKeys.start: start.timeIntervalSince1970,
            WatchKeys.end: end.timeIntervalSince1970
        ]
    }

    private func allDays(_ context: ModelContext) throws -> [WorkDay] {
        try context.fetch(FetchDescriptor<WorkDay>())
    }

    @Test("Une journée reçue par message direct est enregistrée comme par transferUserInfo")
    func createDayByMessageMatchesUserInfo() throws {
        let messageContext = try makeContext()
        let messageID = UUID().uuidString
        var reply: [String: Any]?
        var messageConfirmations = 0
        bridge.process(createDayMessage(id: messageID), in: messageContext,
                       reply: { reply = $0 }, sendUserInfo: { _ in messageConfirmations += 1 })

        let userInfoContext = try makeContext()
        let userInfoID = UUID().uuidString
        var confirmation: [String: Any]?
        bridge.process(createDayMessage(id: userInfoID), in: userInfoContext,
                       reply: nil, sendUserInfo: { confirmation = $0 })

        // Message direct : la réponse porte le résultat, sans transferUserInfo en retour.
        #expect(reply?["submissionID"] as? String == messageID)
        #expect(reply?["saved"] as? Bool == true)
        #expect(messageConfirmations == 0)
        // transferUserInfo : confirmation renvoyée par transferUserInfo.
        #expect(confirmation?["submissionID"] as? String == userInfoID)
        #expect(confirmation?["saved"] as? Bool == true)

        let byMessage = try #require(try allDays(messageContext).first)
        let byUserInfo = try #require(try allDays(userInfoContext).first)
        #expect(try allDays(messageContext).count == 1)
        #expect(try allDays(userInfoContext).count == 1)
        #expect(byMessage.startTime == byUserInfo.startTime)
        #expect(byMessage.endTime == byUserInfo.endTime)
        #expect(abs(byMessage.totalHours - 8) < 0.001)
        #expect(abs(byUserInfo.totalHours - 8) < 0.001)
    }

    @Test("Une commande du chrono reçue par message direct agit comme par transferUserInfo")
    func timerCommandByMessageMatchesUserInfo() throws {
        let context = try makeContext()
        let timer = TimerManager.shared
        timer.reset()
        defer { timer.reset() }
        let start = Date().addingTimeInterval(-2 * 3600)

        let messageID = UUID().uuidString
        var reply: [String: Any]?
        bridge.process(timerMessage("start", id: messageID, start: start, end: start), in: context,
                       reply: { reply = $0 }, sendUserInfo: { _ in })
        #expect(reply?["ok"] as? Bool == true)
        #expect(timer.isActive)
        #expect(UserDefaults.standard.string(forKey: "watch.lastTimerCommandID") == messageID)
        let startedByMessage = timer.startDate

        timer.reset()
        let userInfoID = UUID().uuidString
        bridge.process(timerMessage("start", id: userInfoID, start: start, end: start), in: context,
                       reply: nil, sendUserInfo: { _ in })
        #expect(timer.isActive)
        #expect(timer.startDate == startedByMessage)
        #expect(UserDefaults.standard.string(forKey: "watch.lastTimerCommandID") == userInfoID)
    }

    @Test("Un démarrage reçu par message puis par transferUserInfo après l'arrêt ne relance pas le chrono")
    func lateDuplicateTimerCommandIsIgnored() throws {
        let context = try makeContext()
        let timer = TimerManager.shared
        timer.reset()
        defer { timer.reset() }
        let start = Date().addingTimeInterval(-2 * 3600)
        let startMessage = timerMessage("start", id: UUID().uuidString, start: start, end: start)
        let stopID = UUID().uuidString

        bridge.process(startMessage, in: context, reply: { _ in }, sendUserInfo: { _ in })
        bridge.process(timerMessage("stop", id: stopID, start: start, end: Date()), in: context,
                       reply: { _ in }, sendUserInfo: { _ in })
        #expect(!timer.isActive)
        #expect(try allDays(context).count == 1)

        // Repli transferUserInfo du même démarrage (réponse perdue) : déjà traité.
        var confirmations = 0
        bridge.process(startMessage, in: context, reply: nil, sendUserInfo: { _ in confirmations += 1 })

        #expect(confirmations == 0)
        #expect(!timer.isActive)
        #expect(try allDays(context).count == 1)
        // Le doublon ne remplace pas la dernière commande attendue par la montre.
        #expect(UserDefaults.standard.string(forKey: "watch.lastTimerCommandID") == stopID)
    }

    @Test("Arrêt par message direct avec le démarrage encore en attente sur transferUserInfo : appliqués dans l'ordre")
    func directStopCarriesPendingStart() throws {
        let context = try makeContext()
        let timer = TimerManager.shared
        timer.reset()
        defer { timer.reset() }
        let start = Date().addingTimeInterval(-2 * 3600)
        let startMessage = timerMessage("start", id: UUID().uuidString, start: start, end: start)
        let stopID = UUID().uuidString
        var stopMessage = timerMessage("stop", id: stopID, start: start, end: Date())
        stopMessage[WatchKeys.precedingCommands] = [startMessage]

        // Le message direct arrive avant le transferUserInfo du démarrage.
        var reply: [String: Any]?
        bridge.process(stopMessage, in: context, reply: { reply = $0 }, sendUserInfo: { _ in })
        #expect(reply?["ok"] as? Bool == true)
        #expect(!timer.isActive)
        #expect(try allDays(context).count == 1)

        // Le démarrage livré ensuite par transferUserInfo est déjà traité.
        bridge.process(startMessage, in: context, reply: nil, sendUserInfo: { _ in })
        #expect(!timer.isActive)
        #expect(try allDays(context).count == 1)
        #expect(UserDefaults.standard.string(forKey: "watch.lastTimerCommandID") == stopID)
    }

    @Test("Un arrêt écarté faute de chrono actif s'applique encore s'il revient après le démarrage")
    func discardedStopIsNotMemorized() throws {
        let context = try makeContext()
        let timer = TimerManager.shared
        timer.reset()
        defer { timer.reset() }
        let start = Date().addingTimeInterval(-2 * 3600)
        let stopMessage = timerMessage("stop", id: UUID().uuidString, start: start, end: Date())

        // Arrêt reçu avant le démarrage : écarté, sans effet.
        bridge.process(stopMessage, in: context, reply: { _ in }, sendUserInfo: { _ in })
        #expect(!timer.isActive)
        #expect(try allDays(context).isEmpty)

        bridge.process(timerMessage("start", id: UUID().uuidString, start: start, end: start), in: context,
                       reply: nil, sendUserInfo: { _ in })
        #expect(timer.isActive)

        // Renvoi de l'arrêt par transferUserInfo : il s'applique cette fois.
        bridge.process(stopMessage, in: context, reply: nil, sendUserInfo: { _ in })
        #expect(!timer.isActive)
        #expect(try allDays(context).count == 1)
    }

    @Test("Une journée livrée par les deux voies n'est enregistrée qu'une fois")
    func duplicateCreateDayIsSavedOnce() throws {
        let context = try makeContext()
        let message = createDayMessage(id: UUID().uuidString)
        var reply: [String: Any]?
        var confirmation: [String: Any]?

        bridge.process(message, in: context, reply: { reply = $0 }, sendUserInfo: { _ in })
        bridge.process(message, in: context, reply: nil, sendUserInfo: { confirmation = $0 })

        #expect(try allDays(context).count == 1)
        #expect(reply?["saved"] as? Bool == true)
        #expect(confirmation?["saved"] as? Bool == true)
    }

    @Test("Une journée refusée n'est pas mémorisée comme traitée")
    func rejectedCreateDayIsNotMemorized() throws {
        let context = try makeContext()
        let id = UUID().uuidString
        var invalid = createDayMessage(id: id)
        invalid[WatchKeys.end] = at(7).timeIntervalSince1970

        let first = bridge.receive(invalid, in: context)
        let second = bridge.receive(invalid, in: context)

        #expect(first["saved"] as? Bool == false)
        #expect(second["saved"] as? Bool == false)
        #expect(try allDays(context).isEmpty)
    }
}
