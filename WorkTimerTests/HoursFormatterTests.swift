//
//  HoursFormatterTests.swift
//  WorkTimerTests
//
//  Formateur d'heures partagé par l'app, le widget et la montre (F28, F78, F79, F86).
//

import Foundation
import Testing
@testable import WorkTimer

@Suite("Formateur d'heures partagé")
struct HoursFormatterTests {
    private static let frCH = Locale(identifier: "fr_CH")
    private static let frFR = Locale(identifier: "fr_FR")
    private static let enUS = Locale(identifier: "en_US")
    private static let deCH = Locale(identifier: "de_CH")

    // MARK: - Heures décimales

    @Test("décimal : séparateur de la région", arguments: [
        ("fr_CH", "7.50 h", "7.5 h"),
        ("fr_FR", "7,50 h", "7,5 h"),
        ("en_US", "7.50 h", "7.5 h"),
        ("de_CH", "7.50 h", "7.5 h")
    ])
    func decimalSeparator(identifier: String, twoDigits: String, oneDigit: String) {
        let locale = Locale(identifier: identifier)
        #expect(HoursFormatter(useDecimalHours: true, locale: locale).string(hours: 7.5) == twoDigits)
        #expect(HoursFormatter(useDecimalHours: true, fractionDigits: 1, locale: locale).string(hours: 7.5) == oneDigit)
    }

    @Test("décimal : pas de séparateur de milliers")
    func decimalWithoutGrouping() {
        #expect(HoursFormatter.decimalText(hours: 1234.5, locale: Self.enUS) == "1234.50 h")
        #expect(HoursFormatter.decimalText(hours: 1234.5, locale: Self.frFR) == "1234,50 h")
    }

    @Test("décimal : négatifs, signe et zéro")
    func decimalNegatives() {
        let formatter = HoursFormatter(useDecimalHours: true, locale: Self.frFR)
        #expect(formatter.string(hours: -1.5) == "-1,50 h")
        #expect(formatter.string(seconds: -5_400) == "-1,50 h")
        #expect(formatter.string(hours: 1.25, signed: true) == "+1,25 h")
        #expect(formatter.string(hours: -0.75, signed: true) == "-0,75 h")
        // Une valeur qui s'arrondit à zéro n'a jamais de signe.
        #expect(formatter.string(hours: -0.001) == "0,00 h")
        #expect(formatter.string(hours: -0.001, signed: true) == "0,00 h")
        #expect(formatter.string(hours: 0.001, signed: true) == "0,00 h")
    }

    @Test("préréglages d'horaire : décimale seulement si nécessaire")
    func presetLabels() {
        #expect(HoursFormatter.decimalText(hours: 35, fractionLength: 0...1, locale: Self.frCH) == "35 h")
        #expect(HoursFormatter.decimalText(hours: 37.5, fractionLength: 0...1, locale: Self.frCH) == "37.5 h")
        #expect(HoursFormatter.decimalText(hours: 37.5, fractionLength: 0...1, locale: Self.frFR) == "37,5 h")
        #expect(HoursFormatter.decimalText(hours: 37.5, fractionLength: 0...1, locale: Self.deCH) == "37.5 h")
    }

    // MARK: - Heures-minutes

    @Test("heures-minutes en français : « 7h30 »", arguments: ["fr_CH", "fr_FR"])
    func hoursMinutesFrench(identifier: String) {
        let formatter = HoursFormatter(useDecimalHours: false, locale: Locale(identifier: identifier))
        #expect(formatter.string(hours: 7.5) == "7h30")
        #expect(formatter.string(hours: 8) == "8h00")
        #expect(formatter.string(seconds: 3_659) == "1h01")
        #expect(formatter.string(hours: 100.75) == "100h45")
    }

    @Test("heures-minutes : motif traduit pour l'anglais et l'allemand", arguments: ["en_US", "de_CH"])
    func hoursMinutesTranslatedPattern(identifier: String) {
        let locale = Locale(identifier: identifier)
        let pattern = HoursFormatter.hoursMinutesPattern(locale: locale)
        let text = HoursFormatter(useDecimalHours: false, locale: locale).string(hours: 7.5)
        #expect(text == String(format: pattern, locale: locale, 7, 30))
        #expect(text.contains("7") && text.contains("30"))
        #expect(!text.contains("%"))
    }

    @Test("heures-minutes : pas de deux-points en allemand, une durée n'est pas lue comme une heure du jour",
          arguments: ["de", "de_CH"])
    func germanPatternIsNotTimeOfDay(identifier: String) {
        let pattern = HoursFormatter.hoursMinutesPattern(locale: Locale(identifier: identifier))
        #expect(!pattern.contains(":"))
    }

    @Test("heures-minutes : motifs des catalogues")
    func hoursMinutesExplicitPatterns() {
        #expect(HoursFormatter.hoursMinutesText(totalMinutes: 450, locale: Self.enUS, pattern: "%1$lldh %2$02lldm") == "7h 30m")
        #expect(HoursFormatter.hoursMinutesText(totalMinutes: 450, locale: Self.deCH, pattern: "%1$lld h %2$02lld min") == "7 h 30 min")
        #expect(HoursFormatter.hoursMinutesText(totalMinutes: -135, locale: Self.deCH, pattern: "%1$lld h %2$02lld min") == "-2 h 15 min")
        #expect(HoursFormatter.hoursMinutesText(totalMinutes: 90, signed: true, locale: Self.enUS, pattern: "%1$lldh %2$02lldm") == "+1h 30m")
    }

    @Test("heures-minutes : négatifs, signe et jamais « -0h00 »")
    func hoursMinutesNegatives() {
        let formatter = HoursFormatter(useDecimalHours: false, locale: Self.frCH)
        #expect(formatter.string(hours: -1.5) == "-1h30")
        #expect(formatter.string(seconds: -7_200) == "-2h00")
        #expect(formatter.string(seconds: 5_400, signed: true) == "+1h30")
        #expect(formatter.string(seconds: -2_700, signed: true) == "-0h45")
        #expect(formatter.string(seconds: -20) == "0h00")
        #expect(formatter.string(seconds: -20, signed: true) == "0h00")
        #expect(formatter.string(hours: -0.001) == "0h00")
        #expect(formatter.string(seconds: 0, signed: true) == "0h00")
    }

    // MARK: - Arrondi à la minute (règle du lot 1)

    @Test("arrondi à la minute : aucune minute perdue de 0 à 3000 min")
    func roundingExactMinutes() {
        let formatter = HoursFormatter(useDecimalHours: false, locale: Self.frCH)
        for minutes in 0...3000 {
            let expected = String(format: "%dh%02d", minutes / 60, minutes % 60)
            let hours = Double(minutes * 60) / 3600
            #expect(HoursFormatter.roundedMinutes(hours: hours) == minutes)
            #expect(HoursFormatter.roundedMinutes(seconds: Double(minutes * 60)) == minutes)
            #expect(formatter.string(hours: hours) == expected, "\(minutes) min")
            #expect(formatter.string(seconds: minutes * 60) == expected, "\(minutes) min")
            #expect(formatter.string(hours: -hours) == (minutes == 0 ? expected : "-" + expected), "-\(minutes) min")
        }
    }

    @Test("arrondi au plus proche, pas de troncature")
    func roundingNearest() {
        let formatter = HoursFormatter(useDecimalHours: false, locale: Self.frCH)
        // 7,999 h s'affiche partout « 8h00 » (l'accueil et la liste divergeaient).
        #expect(formatter.string(hours: 7.999) == "8h00")
        #expect(formatter.string(seconds: 29) == "0h00")
        #expect(formatter.string(seconds: 30) == "0h01")
        #expect(HoursFormatter.roundedMinutes(hours: 440.0 / 60) == 440)
    }

    // MARK: - VoiceOver (F79)

    @Test("libellé VoiceOver long", arguments: [
        ("fr_CH", "7 heures et 30 minutes"),
        ("fr_FR", "7 heures et 30 minutes"),
        ("en_US", "7 hours, 30 minutes"),
        ("de_CH", "7 Stunden und 30 Minuten")
    ])
    func spokenText(identifier: String, expected: String) {
        let locale = Locale(identifier: identifier)
        // Le système peut séparer nombre et unité par une espace insécable.
        func plain(_ text: String) -> String {
            text.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
        }
        #expect(plain(HoursFormatter.spokenText(hours: 7.5, locale: locale)) == expected)
        #expect(plain(HoursFormatter(useDecimalHours: true, locale: locale).accessibilityString(seconds: 27_000)) == expected)
    }

    @Test("libellé VoiceOver : négatif, arrondi et chronomètre")
    func spokenTextVariants() {
        let negative = HoursFormatter.spokenText(seconds: -8_100, locale: Self.frCH)
        #expect(negative.contains("2") && negative.contains("15") && negative.contains("heures"))
        #expect(!HoursFormatter.spokenText(hours: 8, locale: Self.enUS).contains(":"))
        #expect(HoursFormatter.spokenText(seconds: 3_605, locale: Self.enUS) == "1 hour")
        let chrono = HoursFormatter.spokenText(seconds: 3_930, includeSeconds: true, locale: Self.enUS)
        #expect(chrono.contains("1 hour") && chrono.contains("5 minutes") && chrono.contains("30 seconds"))
    }

    @Test("durée prononcée signée (Siri, VoiceOver) : signe selon la valeur arrondie, sans deux-points")
    func spokenSignedSeconds() {
        let positive = WorkTimeCalculations.spokenSignedSeconds(45_000)
        #expect(positive == "+" + HoursFormatter.spokenText(totalMinutes: 750))
        #expect(!positive.contains(":"))
        #expect(WorkTimeCalculations.spokenSignedSeconds(-8_100) == "-" + HoursFormatter.spokenText(totalMinutes: 135))
        #expect(WorkTimeCalculations.spokenSignedSeconds(-20) == HoursFormatter.spokenText(totalMinutes: 0))
    }

    // MARK: - Délégation de l'app

    @Test("WorkTimeCalculations et UserSettings délèguent au formateur partagé")
    func appDelegation() {
        let settings = UserSettings(store: nil)
        settings.useDecimalHours = false
        #expect(settings.formatHours(7.5) == HoursFormatter(useDecimalHours: false).string(hours: 7.5))
        settings.useDecimalHours = true
        #expect(settings.formatHours(7.5) == HoursFormatter(useDecimalHours: true).string(hours: 7.5))
        #expect(WorkTimeCalculations.hoursMinutesText(totalMinutes: 450) == HoursFormatter.hoursMinutesText(totalMinutes: 450))
        #expect(WorkTimeCalculations.formattedTimeInterval(-20) == HoursFormatter.hoursMinutesText(totalMinutes: 0))
    }
}
