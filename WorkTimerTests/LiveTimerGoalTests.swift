//
//  LiveTimerGoalTests.swift
//  WorkTimerTests
//
//  Chrono : heure d'atteinte de l'objectif du jour et correction de l'heure d'arrivée.
//

import Testing
import Foundation
import SwiftData
@testable import WorkTimer

@Suite("Chrono — objectif du jour")
struct LiveTimerDailyGoalTests {
    private let calendar = Calendar.current
    private let day: Date

    init() {
        day = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 11))!
    }

    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    @Test("Sans entrée saisie, l'objectif tombe après l'horaire prévu")
    func reachTimeFromSessionOnly() {
        // 2 h travaillées à 10:00 sur 8 h prévues : objectif à 16:00.
        let goal = TimerManager.dailyGoal(
            targetSeconds: 8 * 3600,
            recordedSeconds: 0,
            sessionWorkedSeconds: 2 * 3600,
            isPaused: false,
            now: at(10)
        )
        #expect(goal == .reachedAt(at(16)))
    }

    @Test("Les entrées déjà saisies le même jour avancent l'objectif")
    func recordedEntriesCount() {
        // Matin saisi (4 h) + 1 h de session à 14:00 : il reste 3 h.
        let goal = TimerManager.dailyGoal(
            targetSeconds: 8 * 3600,
            recordedSeconds: 4 * 3600,
            sessionWorkedSeconds: 3600,
            isPaused: false,
            now: at(14)
        )
        #expect(goal == .reachedAt(at(17)))
    }

    @Test("Objectif dépassé : le dépassement est renvoyé, même en pause")
    func reachedReportsOvertime() {
        let running = TimerManager.dailyGoal(
            targetSeconds: 8 * 3600,
            recordedSeconds: 3 * 3600,
            sessionWorkedSeconds: 5 * 3600 + 1500,
            isPaused: false,
            now: at(18)
        )
        #expect(running == .reached(overtimeSeconds: 1500))

        let paused = TimerManager.dailyGoal(
            targetSeconds: 8 * 3600,
            recordedSeconds: 0,
            sessionWorkedSeconds: 8 * 3600,
            isPaused: true,
            now: at(18)
        )
        #expect(paused == .reached(overtimeSeconds: 0))
    }

    @Test("En pause avant l'objectif : pas d'heure")
    func pausedHasNoTime() {
        let goal = TimerManager.dailyGoal(
            targetSeconds: 8 * 3600,
            recordedSeconds: 0,
            sessionWorkedSeconds: 3600,
            isPaused: true,
            now: at(10)
        )
        #expect(goal == nil)
    }

    @Test("Jour non travaillé : rien n'est affiché")
    func restDayHasNoGoal() {
        let goal = TimerManager.dailyGoal(
            targetSeconds: 0,
            recordedSeconds: 0,
            sessionWorkedSeconds: 3600,
            isPaused: false,
            now: at(10)
        )
        #expect(goal == nil)
    }

    @Test("Cible et heures saisies suivent les règles du solde du jour")
    func baseFollowsDailyRules() {
        let morning = WorkDay(date: day, totalHours: 4, type: .work)
        let training = WorkDay(date: day, totalHours: 1, type: .training)
        let deleted = WorkDay(date: day, totalHours: 3, type: .work)
        deleted.isDeleted = true

        let plain = TimerManager.dailyGoalBase(expectedHours: 8, entries: [morning, training, deleted])
        #expect(plain.targetSeconds == 8 * 3600)
        #expect(plain.recordedSeconds == 5 * 3600)

        let halfDay = WorkDay(date: day, type: .halfDayVacation)
        let reduced = TimerManager.dailyGoalBase(expectedHours: 8, entries: [halfDay])
        #expect(reduced.targetSeconds == 4 * 3600)
        #expect(reduced.recordedSeconds == 0)

        let holiday = WorkDay(date: day, type: .holiday)
        #expect(TimerManager.dailyGoalBase(expectedHours: 8, entries: [holiday]).targetSeconds == 0)
        #expect(TimerManager.dailyGoalBase(expectedHours: 0, entries: []).targetSeconds == 0)
    }
}

@Suite("Chrono — correction de l'heure d'arrivée", .serialized)
@MainActor
struct LiveTimerAdjustStartTests {
    private let calendar = Calendar.current

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 11) -> Date {
        let date = calendar.date(from: DateComponents(year: 2026, month: 3, day: day))!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)!
    }

    @Test("Bornes : pas dans le futur, pas avant la veille, pas après une pause")
    func rangeBounds() throws {
        let now = at(10)
        let plain = try #require(TimerManager.startAdjustmentRange(
            now: now, pauseStartedAt: nil, pausedAccumulated: 0, calendar: calendar))
        #expect(plain.upperBound == now)
        // Minuit de la veille, ramené à 24 h en arrière au plus.
        #expect(plain.lowerBound >= at(0, day: 10))
        #expect(plain.lowerBound == now.addingTimeInterval(-TimerManager.maximumSessionSeconds))

        let paused = try #require(TimerManager.startAdjustmentRange(
            now: now, pauseStartedAt: at(9, 30), pausedAccumulated: 0, calendar: calendar))
        #expect(paused.upperBound == at(9, 30))

        // 20 min de pauses déjà prises : l'arrivée doit les laisser tenir.
        let withBreaks = try #require(TimerManager.startAdjustmentRange(
            now: now, pauseStartedAt: nil, pausedAccumulated: 1200, calendar: calendar))
        #expect(withBreaks.upperBound == at(9, 40))
    }

    @Test("adjustStart corrige l'arrivée, garde les pauses et publie l'état partagé")
    func adjustStartUpdatesState() {
        let timer = TimerManager.shared
        timer.reset()
        defer { timer.reset() }

        timer.start(at: at(8, 30))
        timer.pause(at: at(9))
        timer.resume(at: at(9, 10))

        #expect(timer.adjustStart(to: at(8, 15), now: at(10)))
        #expect(timer.startDate == at(8, 15))
        #expect(timer.pausedAccumulated == 600)
        #expect(SharedTimerState.read().startDate == at(8, 15))
        #expect(timer.workedSeconds(at: at(10)) == TimeInterval(105 * 60 - 600))
    }

    @Test("adjustStart ramène une heure hors bornes dans la plage")
    func adjustStartClamps() {
        let timer = TimerManager.shared
        timer.reset()
        defer { timer.reset() }

        timer.start(at: at(8))
        // Dans le futur : ramenée à maintenant.
        #expect(timer.adjustStart(to: at(11), now: at(10)))
        #expect(timer.startDate == at(10))

        // Plus de 24 h en arrière : ramenée à la borne basse.
        #expect(timer.adjustStart(to: at(6, day: 9), now: at(10)))
        #expect(timer.startDate == at(10, day: 10))

        // Après le début de la pause en cours : ramenée au début de la pause.
        timer.pause(at: at(9, 30))
        #expect(timer.adjustStart(to: at(9, 45), now: at(10)))
        #expect(timer.startDate == at(9, 30))
    }

    @Test("Sans session, adjustStart ne fait rien")
    func adjustStartWithoutSession() {
        let timer = TimerManager.shared
        timer.reset()
        #expect(!timer.adjustStart(to: at(8), now: at(10)))
        #expect(timer.startDate == nil)
        #expect(timer.startAdjustmentRange(now: at(10)) == nil)
    }
}
