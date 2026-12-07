//
//  WorkScheduleRoundingTests.swift
//  WorkTimerTests
//
//  Réglages d'horaire : valeurs exactes (pas d'arrondi enregistré), sélecteur par
//  jour à la minute près et choix de la forme de pluriel des textes des réglages.
//

import Foundation
import Testing
@testable import WorkTimer

@Suite("Horaires — arrondis et pluriels des réglages")
@MainActor
struct WorkScheduleRoundingTests {

    // MARK: - Horaire quotidien exact (F55)

    @Test("40 h sur 6 jours : l'horaire quotidien garde la valeur exacte")
    func dailyHoursStayExact() {
        let settings = UserSettings(store: nil)
        settings.useCustomDailyHours = false
        settings.editContract(effective: Date()) {
            settings.workingDays = [true, true, true, true, true, true, false]
            settings.weeklyHours = 40
        }
        #expect(settings.standardDailyHours == 40.0 / 6.0)
        #expect(settings.standardDailyHours != 6.67)
    }

    // MARK: - Sélecteur par jour (F56)

    @Test("8,2 h s'affiche 8 h 12, sans arrondi au quart d'heure")
    func componentsKeepMinutes() {
        let value = DailyHoursPickerValue.components(hours: 8.2)
        #expect(value.hours == 8)
        #expect(value.minutes == 12)
    }

    @Test("Les bornes restent entre 0 et 24 h")
    func componentsAreClamped() {
        #expect(DailyHoursPickerValue.components(hours: 24).hours == 24)
        #expect(DailyHoursPickerValue.components(hours: 24).minutes == 0)
        #expect(DailyHoursPickerValue.components(hours: 30).hours == 24)
        #expect(DailyHoursPickerValue.components(hours: -1).hours == 0)
        #expect(DailyHoursPickerValue.components(hours: .nan).hours == 0)
        // 7,9999 h s'arrondit à 8 h 00, jamais à « 7 h 60 ».
        let almostEight = DailyHoursPickerValue.components(hours: 7.9999)
        #expect(almostEight.hours == 8)
        #expect(almostEight.minutes == 0)
    }

    @Test("Enregistrer sans toucher aux roues ne change rien", arguments: [8.2, 41.5 / 6.0, 40.0 / 6.0, 7.5, 0])
    func unchangedSelectionSavesNothing(original: Double) {
        let wheels = DailyHoursPickerValue.components(hours: original)
        #expect(DailyHoursPickerValue.valueToSave(
            original: original, hours: wheels.hours, minutes: wheels.minutes) == nil)
    }

    @Test("Une minute de plus est enregistrée à la minute près")
    func changedSelectionIsSaved() throws {
        let saved = try #require(DailyHoursPickerValue.valueToSave(original: 8.2, hours: 8, minutes: 13))
        #expect(abs(saved - (8.0 + 13.0 / 60.0)) < 1e-9)
        #expect(DailyHoursPickerValue.valueToSave(original: 8, hours: 24, minutes: 30) == 24)
    }

    // MARK: - Pluriels (F82)

    @Test("Français : singulier sous 2, comme le PDF")
    func pluralFormFrench() {
        let fr = Locale(identifier: "fr")
        #expect(SettingsPlural.key("k", count: 0, showsDecimals: false, locale: fr) == "k.one")
        #expect(SettingsPlural.key("k", count: 1, showsDecimals: false, locale: fr) == "k.one")
        #expect(SettingsPlural.key("k", count: 0.5, showsDecimals: true, locale: fr) == "k.one")
        #expect(SettingsPlural.key("k", count: 1.5, showsDecimals: true, locale: fr) == "k.one")
        #expect(SettingsPlural.key("k", count: 1.96, showsDecimals: true, locale: fr) == "k.other")
        #expect(SettingsPlural.key("k", count: 2, showsDecimals: false, locale: fr) == "k.other")
        #expect(SettingsPlural.key("k", count: 25, showsDecimals: false, locale: fr) == "k.other")
    }

    @Test("Anglais et allemand : singulier seulement pour 1 sans décimale")
    func pluralFormEnglishGerman() {
        for identifier in ["en", "de", "de-CH"] {
            let locale = Locale(identifier: identifier)
            #expect(SettingsPlural.key("k", count: 1, showsDecimals: false, locale: locale) == "k.one")
            #expect(SettingsPlural.key("k", count: 1, showsDecimals: true, locale: locale) == "k.other")
            #expect(SettingsPlural.key("k", count: 0, showsDecimals: false, locale: locale) == "k.other")
            #expect(SettingsPlural.key("k", count: 0.5, showsDecimals: true, locale: locale) == "k.other")
            #expect(SettingsPlural.key("k", count: 2, showsDecimals: false, locale: locale) == "k.other")
        }
    }
}
