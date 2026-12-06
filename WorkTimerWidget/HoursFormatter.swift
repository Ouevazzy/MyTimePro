//
//  HoursFormatter.swift
//  WorkTimer (app, widget et montre)
//
//  Formateur d'heures unique, compilé dans l'app, le widget et la montre
//  (exceptions de cible dans project.pbxproj, sur le modèle de TimerIntents.swift).
//  Il ne dépend pas de UserSettings : chaque cible lui passe son réglage décimal.
//

import Foundation

/// Affiche une durée en heures décimales (« 7.50 h » / « 7,50 h » selon la région)
/// ou en heures-minutes (« 7h30 » en français, motif traduit pour les autres langues).
///
/// Règles communes :
/// - arrondi à la minute la plus proche (`Int((hours * 60).rounded())`), jamais de troncature ;
/// - pas de « -0h00 » ni de « -0.00 h » : le signe suit la valeur arrondie ;
/// - libellé VoiceOver long (« 7 heures et 30 minutes ») via `Duration`.
struct HoursFormatter {
    /// Clé du motif heures-minutes dans les catalogues de l'app, du widget et de la montre.
    /// Arguments : %1$lld heures, %2$lld minutes (0…59).
    static let hoursMinutesKey = "time.hoursMinutes"
    /// Motif français, utilisé tant que le catalogue ne fournit pas la clé.
    static let defaultHoursMinutesPattern = "%1$lldh%2$02lld"
    /// Unité ajoutée aux heures décimales, comme l'affichage historique de l'app.
    static let decimalUnitSuffix = " h"

    /// `true` : heures décimales ; `false` : heures-minutes.
    var useDecimalHours: Bool
    /// Chiffres après la virgule en mode décimal.
    var fractionDigits: Int = 2
    var locale: Locale = .current
    /// Catalogue où chercher le motif heures-minutes (celui de la cible par défaut).
    var bundle: Bundle = .main

    init(useDecimalHours: Bool, fractionDigits: Int = 2, locale: Locale = .current, bundle: Bundle = .main) {
        self.useDecimalHours = useDecimalHours
        self.fractionDigits = fractionDigits
        self.locale = locale
        self.bundle = bundle
    }

    // MARK: - Format selon le réglage

    /// Durée exprimée en heures. `signed` ajoute « + » devant une valeur positive.
    func string(hours: Double, signed: Bool = false) -> String {
        if useDecimalHours {
            return Self.decimalText(hours: hours, fractionDigits: fractionDigits, signed: signed, locale: locale)
        }
        return Self.hoursMinutesText(totalMinutes: Self.roundedMinutes(hours: hours), signed: signed, locale: locale, bundle: bundle)
    }

    /// Durée exprimée en secondes.
    func string(seconds: Double, signed: Bool = false) -> String {
        string(hours: seconds / 3600, signed: signed)
    }

    /// Durée exprimée en secondes entières.
    func string(seconds: Int, signed: Bool = false) -> String {
        string(seconds: Double(seconds), signed: signed)
    }

    /// Libellé VoiceOver long (« 7 heures et 30 minutes »), quel que soit le réglage.
    func accessibilityString(hours: Double) -> String {
        Self.spokenText(hours: hours, locale: locale)
    }

    /// Libellé VoiceOver long pour une durée en secondes.
    func accessibilityString(seconds: Double) -> String {
        Self.spokenText(seconds: seconds, locale: locale)
    }

    // MARK: - Arrondi

    /// Minutes arrondies au plus proche. Une troncature perdait une minute sur des
    /// durées exactes (123 min → « 2h02 ») à cause de l'imprécision des nombres à virgule.
    static func roundedMinutes(hours: Double) -> Int {
        Int((hours * 60).rounded())
    }

    /// Minutes arrondies au plus proche pour une durée en secondes.
    static func roundedMinutes(seconds: Double) -> Int {
        Int((seconds / 60).rounded())
    }

    // MARK: - Heures décimales

    /// Nombre seul (« 7.5 », « 7,50 ») dans le format de la région, sans séparateur
    /// de milliers. Une valeur qui s'arrondit à zéro s'écrit sans signe « - ».
    static func decimalNumber(_ hours: Double, fractionLength: ClosedRange<Int>, locale: Locale = .current) -> String {
        let value = roundedValue(hours, fractionDigits: fractionLength.upperBound)
        return value.formatted(.number.precision(.fractionLength(fractionLength)).grouping(.never).locale(locale))
    }

    /// Valeur arrondie au nombre de décimales affichées ; zéro reste positif.
    private static func roundedValue(_ hours: Double, fractionDigits: Int) -> Double {
        let scale = pow(10, Double(max(0, fractionDigits)))
        let rounded = (hours * scale).rounded() / scale
        return rounded == 0 ? 0 : rounded
    }

    /// Heures décimales avec unité : « 7.50 h », « +1.25 h », « -0.75 h ».
    static func decimalText(hours: Double, fractionDigits: Int = 2, signed: Bool = false, locale: Locale = .current) -> String {
        decimalText(hours: hours, fractionLength: fractionDigits...fractionDigits, signed: signed, locale: locale)
    }

    /// Variante avec un nombre de décimales variable (« 35 h », « 37.5 h »).
    static func decimalText(hours: Double, fractionLength: ClosedRange<Int>, signed: Bool = false, locale: Locale = .current) -> String {
        let isPositive = roundedValue(hours, fractionDigits: fractionLength.upperBound) > 0
        let number = decimalNumber(hours, fractionLength: fractionLength, locale: locale)
        return (signed && isPositive ? "+" : "") + number + decimalUnitSuffix
    }

    // MARK: - Heures-minutes

    /// Motif heures-minutes de la langue de `locale` (« %1$lldh%2$02lld » en français).
    static func hoursMinutesPattern(locale: Locale = .current, bundle: Bundle = .main) -> String {
        var source = bundle
        // Autre langue que celle de l'interface (rapport PDF, tests) : on lit le
        // dossier .lproj correspondant ; sinon, la langue choisie par le système.
        if locale.identifier != Locale.current.identifier,
           let language = Bundle.preferredLocalizations(from: bundle.localizations, forPreferences: [locale.identifier]).first,
           let path = bundle.path(forResource: language, ofType: "lproj"),
           let localized = Bundle(path: path) {
            source = localized
        }
        return source.localizedString(forKey: hoursMinutesKey, value: defaultHoursMinutesPattern, table: nil)
    }

    /// « 7h30 » pour un nombre entier de minutes. Le signe « - » n'apparaît que si la
    /// valeur est négative (jamais « -0h00 ») ; `signed` ajoute « + » si elle est positive.
    static func hoursMinutesText(
        totalMinutes: Int,
        signed: Bool = false,
        locale: Locale = .current,
        bundle: Bundle = .main,
        pattern: String? = nil
    ) -> String {
        let sign = totalMinutes < 0 ? "-" : (signed && totalMinutes > 0 ? "+" : "")
        let magnitude = abs(totalMinutes)
        let format = pattern ?? hoursMinutesPattern(locale: locale, bundle: bundle)
        return sign + String(format: format, locale: locale, magnitude / 60, magnitude % 60)
    }

    // MARK: - VoiceOver

    /// « 7 heures et 30 minutes », « -2 hours, 15 minutes », arrondi à la minute.
    static func spokenText(hours: Double, locale: Locale = .current) -> String {
        spokenText(totalMinutes: roundedMinutes(hours: hours), locale: locale)
    }

    /// Libellé long pour des secondes. `includeSeconds` garde les secondes (chronomètre).
    static func spokenText(seconds: Double, includeSeconds: Bool = false, locale: Locale = .current) -> String {
        guard includeSeconds else {
            return spokenText(totalMinutes: roundedMinutes(seconds: seconds), locale: locale)
        }
        let style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes, .seconds], width: .wide).locale(locale)
        return Duration.seconds(Int(seconds.rounded())).formatted(style)
    }

    /// Libellé long pour un nombre entier de minutes.
    static func spokenText(totalMinutes: Int, locale: Locale = .current) -> String {
        let style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: .wide).locale(locale)
        return Duration.seconds(totalMinutes * 60).formatted(style)
    }
}
