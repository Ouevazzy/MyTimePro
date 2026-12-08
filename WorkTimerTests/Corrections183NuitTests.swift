//
//  Corrections183NuitTests.swift
//  WorkTimerTests
//
//  Saisie à la main d'une journée de nuit : une fin avant le début désigne
//  le lendemain, sans interrupteur.
//

import Foundation
import SwiftData
import Testing
@testable import WorkTimer

@MainActor
@Suite("Formulaire — journée de nuit saisie à la main")
struct Corrections183NuitTests {
    private let calendar = Calendar.current

    /// Mardi 10 mars 2026, loin des changements d'heure.
    private var day: Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: 10))!
    }

    private var nextDay: Date {
        calendar.date(byAdding: .day, value: 1, to: day)!
    }

    private func time(_ hour: Int, _ minute: Int = 0, on date: Date? = nil) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date ?? day)!
    }

    /// État du formulaire : heures affichées sur le jour choisi et nuit permise ou non.
    private struct FormTimes {
        var start: Date
        var end: Date
        var allowsOvernight: Bool
    }

    private func edit(_ edited: WorkDayFormDraft.EditedTime, to value: Date, in form: FormTimes) -> FormTimes {
        let result = WorkDayFormDraft.timesAfterEditing(
            edited,
            start: edited == .start ? value : form.start,
            end: edited == .end ? value : form.end,
            allowsOvernight: form.allowsOvernight
        )
        return FormTimes(start: result.start, end: result.end, allowsOvernight: result.allowsOvernight)
    }

    private func draft(_ form: FormTimes, breakSeconds: TimeInterval = 0) -> WorkDayFormDraft {
        WorkDayFormDraft(
            date: day,
            type: .work,
            startTime: form.start,
            endTime: form.end,
            breakSeconds: breakSeconds,
            bonusAmount: 0,
            note: "",
            endsNextDay: WorkDayFormDraft.endsNextDay(
                start: form.start,
                end: form.end,
                allowsOvernight: form.allowsOvernight
            )
        )
    }

    /// Nouvelle journée préremplie avec des dernières heures de jour (8 h – 17 h).
    private var usualDay: FormTimes {
        FormTimes(start: time(8), end: time(17), allowsOvernight: false)
    }

    @Test("Fin 6 h après un début 22 h : nuit de 8 h, fin le lendemain")
    func endBeforeStartEndsNextDay() {
        var form = edit(.start, to: time(22), in: usualDay)
        #expect(form.end == time(23))
        #expect(!form.allowsOvernight)

        form = edit(.end, to: time(6), in: form)
        #expect(form.start == time(22))
        #expect(form.end == time(6))
        #expect(form.allowsOvernight)

        let night = draft(form)
        #expect(night.validationIssue == nil)
        #expect(night.netWorkedSeconds == TimeInterval(8 * 3600))
        #expect(night.normalizedStartTime == time(22))
        #expect(night.normalizedEndTime == time(6, on: nextDay))

        // Pause déduite comme pour une journée de jour.
        #expect(draft(form, breakSeconds: 3600).netWorkedSeconds == TimeInterval(7 * 3600))
    }

    @Test("Fin réglée avant le début : le début ne bouge plus")
    func endFirstThenStart() {
        var form = edit(.end, to: time(6), in: usualDay)
        #expect(form.start == time(8))
        #expect(form.allowsOvernight)

        form = edit(.start, to: time(22), in: form)
        #expect(form.start == time(22))
        #expect(form.end == time(6))

        let night = draft(form)
        #expect(night.netWorkedSeconds == TimeInterval(8 * 3600))
        #expect(night.normalizedEndTime == time(6, on: nextDay))
    }

    @Test("8 h – 17 h reste une journée du même jour")
    func dayShiftStaysSameDay() {
        let form = edit(.end, to: time(17), in: usualDay)
        #expect(!form.allowsOvernight)

        let workDay = draft(form, breakSeconds: 3600)
        #expect(workDay.validationIssue == nil)
        #expect(workDay.netWorkedSeconds == TimeInterval(8 * 3600))
        #expect(workDay.normalizedEndTime == time(17))
    }

    @Test("Une fin choisie de nouveau après le début ramène la plage au même jour")
    func editingBackToSameDay() {
        var form = FormTimes(start: time(22), end: time(6), allowsOvernight: true)
        form = edit(.end, to: time(23, 30), in: form)
        #expect(!form.allowsOvernight)

        let evening = draft(form)
        #expect(evening.normalizedEndTime == time(23, 30))
        #expect(evening.netWorkedSeconds == TimeInterval(90 * 60))

        // Et de nouveau la nuit si la fin repasse avant le début.
        form = edit(.end, to: time(5), in: form)
        #expect(form.allowsOvernight)
        #expect(draft(form).netWorkedSeconds == TimeInterval(7 * 3600))
    }

    @Test("Début repoussé après la fin : la fin suit d'une heure, même après minuit")
    func startPastEndShiftsEnd() {
        let evening = edit(.start, to: time(18), in: usualDay)
        #expect(evening.end == time(19))
        #expect(!evening.allowsOvernight)

        let late = edit(.start, to: time(23, 30), in: usualDay)
        #expect(late.end == time(0, 30))
        #expect(late.allowsOvernight)
        let lateDraft = draft(late)
        #expect(lateDraft.validationIssue == nil)
        #expect(lateDraft.netWorkedSeconds == TimeInterval(3600))
        #expect(lateDraft.normalizedEndTime == time(0, 30, on: nextDay))
    }

    @Test("Fin égale au début : même jour, 0 h, enregistrement impossible")
    func endEqualToStartStaysSameDay() {
        // Comme sur la montre : seule une fin strictement avant le début passe au lendemain.
        let form = edit(.end, to: time(8), in: usualDay)
        #expect(form.start == time(8))
        #expect(form.end == time(8))
        #expect(!form.allowsOvernight)

        let empty = draft(form)
        #expect(empty.normalizedEndTime == time(8))
        #expect(empty.netWorkedSeconds == 0)
        #expect(empty.validationIssue == .invalidDuration)
        #expect(!empty.isValid)

        // Même depuis une nuit : une fin ramenée sur le début ne donne pas 24 h.
        let night = FormTimes(start: time(22), end: time(6), allowsOvernight: true)
        let collapsed = edit(.end, to: time(22), in: night)
        #expect(!collapsed.allowsOvernight)
        #expect(!draft(collapsed).isValid)
    }

    /// Dernières heures de jour : une ouverture en nuit ne peut venir que de l'entrée.
    private let lastDayStart = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: .now)!
    private let lastDayEnd = Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: .now)!

    /// État du formulaire à l'ouverture d'une entrée, dérivé comme dans la vue.
    private func openedForm(_ workDay: WorkDay) -> FormTimes {
        FormTimes(
            start: WorkDayFormDraft.time(workDay.startTime ?? lastDayStart, on: workDay.date)!,
            end: WorkDayFormDraft.time(workDay.endTime ?? lastDayEnd, on: workDay.date)!,
            allowsOvernight: WorkDayFormDraft.endsOnLaterDay(
                workDay,
                lastStartTime: lastDayStart,
                lastEndTime: lastDayEnd
            )
        )
    }

    private func storedNight(breakDuration: TimeInterval) -> WorkDay {
        WorkDay(
            date: day,
            startTime: time(22),
            endTime: time(6, on: nextDay),
            breakDuration: breakDuration,
            totalHours: 8 - breakDuration / 3600,
            type: .work
        )
    }

    @Test("Ouverture : nuit permise selon l'entrée enregistrée ou les dernières heures")
    func opensAsOvernight() {
        #expect(WorkDayFormDraft.endsOnLaterDay(storedNight(breakDuration: 0), lastStartTime: lastDayStart, lastEndTime: lastDayEnd))

        let dayShift = WorkDay(date: day, startTime: time(8), endTime: time(17), breakDuration: 0, totalHours: 9, type: .work)
        #expect(!WorkDayFormDraft.endsOnLaterDay(dayShift, lastStartTime: time(22), lastEndTime: time(6)))

        // Nouvelle entrée : les dernières heures décident.
        let newEntry = WorkDay(date: day, type: .work)
        #expect(WorkDayFormDraft.endsOnLaterDay(newEntry, lastStartTime: time(22), lastEndTime: time(6)))
        #expect(!WorkDayFormDraft.endsOnLaterDay(newEntry, lastStartTime: lastDayStart, lastEndTime: lastDayEnd))
    }

    @Test("Modifier la fin d'une nuit déjà enregistrée garde la fin le lendemain")
    func editingExistingNight() {
        let existing = storedNight(breakDuration: 1800)
        // Le formulaire affiche les heures sur le jour de l'entrée, nuit permise.
        var form = openedForm(existing)
        #expect(form.start == time(22))
        #expect(form.end == time(6))
        #expect(form.allowsOvernight)

        form = edit(.end, to: time(7), in: form)
        #expect(form.allowsOvernight)

        draft(form, breakSeconds: existing.breakDuration).apply(to: existing)
        #expect(existing.startTime == time(22))
        #expect(existing.endTime == time(7, on: nextDay))
        #expect(existing.totalHours == 8.5)
    }

    @Test("Modifier le début d'une nuit déjà enregistrée : la fin reste à 6 h le lendemain")
    func editingStartOfExistingNight() {
        let existing = storedNight(breakDuration: 0)
        var form = openedForm(existing)
        #expect(form.allowsOvernight)

        form = edit(.start, to: time(23), in: form)
        #expect(form.start == time(23))
        #expect(form.end == time(6))
        #expect(form.allowsOvernight)

        let shorter = draft(form)
        #expect(shorter.validationIssue == nil)
        #expect(shorter.netWorkedSeconds == TimeInterval(7 * 3600))

        shorter.apply(to: existing)
        #expect(existing.startTime == time(23))
        #expect(existing.endTime == time(6, on: nextDay))
        #expect(existing.totalHours == 7)
    }

    @Test("Début d'une nuit placé sur la fin ou avant elle : retour sur un seul jour")
    func startMovedOntoNightEnd() {
        let night = FormTimes(start: time(22), end: time(6), allowsOvernight: true)

        let onEnd = edit(.start, to: time(6), in: night)
        #expect(!onEnd.allowsOvernight)
        #expect(!draft(onEnd).isValid)

        let beforeEnd = edit(.start, to: time(5), in: night)
        #expect(!beforeEnd.allowsOvernight)
        #expect(draft(beforeEnd).netWorkedSeconds == 3600)
    }

    @Test("Secondes héritées du chrono : une fin affichée égale au début reste 0 h")
    func secondsAreIgnored() {
        let start = calendar.date(bySettingHour: 8, minute: 0, second: 42, of: day)!
        let end = calendar.date(bySettingHour: 8, minute: 0, second: 10, of: day)!
        let form = edit(.end, to: end, in: FormTimes(start: start, end: time(17), allowsOvernight: false))
        #expect(!form.allowsOvernight)
    }
}
