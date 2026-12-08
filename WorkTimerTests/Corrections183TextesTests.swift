//
//  Corrections183TextesTests.swift
//  WorkTimerTests
//
//  Textes corrigés en 1.8.3 : solde annoncé par Siri, exemples du format des
//  heures à l'export, pluriels du recalcul dans Diagnostics.
//

import Foundation
import PDFKit
import Testing
@testable import WorkTimer

@MainActor
@Suite("Corrections 1.8.3 : textes")
struct Corrections183TextesTests {
    /// Catalogue d'une langue précise, comme LocalizationCatalogTests.
    private func bundle(_ language: String) throws -> Bundle {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        return try #require(Bundle(path: path))
    }

    // MARK: - Siri : solde d'heures

    @Test("Siri (heures-minutes) : un solde qui s'arrondit à 0 minute donne le message « à zéro »", arguments: [20, -20, 29, -29, 0])
    func siriZeroUsesRoundedMinutes(seconds: Int) {
        #expect(GetOvertimeIntent.message(overtimeSeconds: seconds, duration: "X", useDecimalHours: false)
            == "siri.dialog.overtime.zero".localized)
    }

    @Test("Siri (heures-minutes) : le sens suit la valeur arrondie à la minute")
    func siriSignFollowsRoundedValue() {
        #expect(GetOvertimeIntent.message(overtimeSeconds: 40, duration: "X", useDecimalHours: false)
            == "siri.dialog.overtime.positive".localized("X"))
        #expect(GetOvertimeIntent.message(overtimeSeconds: -3600, duration: "X", useDecimalHours: false)
            == "siri.dialog.overtime.negative".localized("X"))
    }

    @Test("Siri (décimal) : 20 s s'affichent « 0.01 h », le message suit le centième d'heure")
    func siriDecimalUsesHundredths() {
        #expect(GetOvertimeIntent.message(overtimeSeconds: 20, duration: "X", useDecimalHours: true)
            == "siri.dialog.overtime.positive".localized("X"))
        #expect(GetOvertimeIntent.message(overtimeSeconds: -20, duration: "X", useDecimalHours: true)
            == "siri.dialog.overtime.negative".localized("X"))
        // 17 s = 0,0047 h : « 0.00 h », donc solde à zéro.
        for seconds in [0, 17, -17] {
            #expect(GetOvertimeIntent.message(overtimeSeconds: seconds, duration: "X", useDecimalHours: true)
                == "siri.dialog.overtime.zero".localized, "\(seconds) s")
        }
    }

    @Test("Siri : le message a le signe du solde écrit par le formateur partagé", arguments: [false, true])
    func siriMessageMatchesFormatterSign(useDecimalHours: Bool) {
        // Locale fixe : signe « - » ASCII quel que soit le simulateur.
        let formatter = HoursFormatter(useDecimalHours: useDecimalHours, locale: Locale(identifier: "en_US_POSIX"))
        for seconds in [-3600, -40, -30, -29, -20, -18, -17, 0, 17, 18, 20, 29, 30, 40, 3600] {
            let shown = formatter.string(seconds: seconds, signed: true)
            let expected = shown.hasPrefix("+") ? "siri.dialog.overtime.positive".localized("X")
                : shown.hasPrefix("-") ? "siri.dialog.overtime.negative".localized("X")
                : "siri.dialog.overtime.zero".localized
            #expect(GetOvertimeIntent.message(overtimeSeconds: seconds, duration: "X", useDecimalHours: useDecimalHours)
                == expected, "\(seconds) s affichées « \(shown) »")
        }
    }

    @Test("Siri (français) : pas de « heures d'heures »")
    func siriFrenchWording() throws {
        let fr = try bundle("fr")
        let duration = "2 heures et 30 minutes"
        for key in ["siri.dialog.overtime.positive", "siri.dialog.overtime.negative"] {
            let format = fr.localizedString(forKey: key, value: nil, table: nil)
            let sentence = String(format: format, duration)
            #expect(sentence.contains(duration), "\(key)")
            #expect(!sentence.contains("d'heures"), "\(key) : \(sentence)")
        }
    }

    // MARK: - Exemples du format des heures

    @Test("Feuille d'heures : l'exemple est celui que le fichier contient", arguments: [false, true])
    func timesheetExample(decimal: Bool) {
        let example = Timesheet.duration(8 * 60 + 30, decimal: decimal)
        let key = decimal ? "export.hourFormat.decimal" : "export.hourFormat.standard"
        #expect(TimesheetExportView.hourFormatLabel(decimal: decimal) == key.localized(example))
        #expect(TimesheetExportView.hourFormatLabel(decimal: decimal).contains(decimal ? "8.50" : "8:30"))
        #expect(!TimesheetExportView.hourFormatLabel(decimal: decimal).contains("%@"))
    }

    /// Exemple entre parenthèses du libellé PDF, extrait autour du « %@ » du catalogue.
    private func pdfLabelExample(decimal: Bool) throws -> String {
        let label = PDFExportView.hourFormatLabel(decimal: decimal, format: .pdf)
        let key = decimal ? "export.hourFormat.decimal" : "export.hourFormat.standard"
        let parts = key.localized.components(separatedBy: "%@")
        try #require(parts.count == 2, "\(key) : un seul « %@ » attendu")
        try #require(label.hasPrefix(parts[0]) && label.hasSuffix(parts[1]), "\(label)")
        return String(label.dropFirst(parts[0].count).dropLast(parts[1].count))
    }

    @Test("Rapport PDF : l'exemple est le texte que le tableau du PDF écrit pour 8,5 h", arguments: [false, true])
    func pdfReportExample(decimal: Bool) throws {
        let example = try pdfLabelExample(decimal: decimal)
        let otherExample = try pdfLabelExample(decimal: !decimal)
        #expect(!example.isEmpty)

        // Rapport mensuel réel : une journée de 8,5 h et une de 1 h, sans solde.
        // Le total (9,5 h) et la moyenne (4,75 h) diffèrent : seul le tableau
        // des journées écrit 8,5 h.
        let calendar = Calendar.current
        let first = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12)))
        let second = try #require(calendar.date(byAdding: .day, value: 1, to: first))
        let workDays = [
            WorkDay(date: first, totalHours: 8.5, overtimeSeconds: 0, type: .work),
            WorkDay(date: second, totalHours: 1, overtimeSeconds: 0, type: .work)
        ]
        var theme = PDFService.PDFTheme()
        theme.useDecimalHours = decimal
        theme.includeSummaryCharts = false
        let data = try #require(PDFService.shared.generateReport(for: first, workDays: workDays, theme: theme))
        let text = try #require(PDFDocument(data: data)?.string)
        #expect(text.contains(example), "« \(example) » absent du PDF")
        #expect(!text.contains(otherExample), "« \(otherExample) » (autre format) présent dans le PDF")

        // Textes attendus en clair pour la langue du rapport (celle de l'app) ;
        // le séparateur décimal suit la région du rapport.
        let language = Bundle.main.preferredLocalizations.first ?? "fr"
        let separator = PDFService.shared.reportLocale.decimalSeparator ?? "."
        let expected: [String: (standard: String, decimal: String)] = [
            "fr": ("Standard (8h30)", "Décimal (8\(separator)50 h)"),
            "en": ("Standard (8h 30m)", "Decimal (8\(separator)50 h)"),
            "de": ("Standard (8 h 30 min)", "Dezimal (8\(separator)50 h)"),
            "de-CH": ("Standard (8 h 30 min)", "Dezimal (8\(separator)50 h)")
        ]
        let strings = try #require(expected[language], "Langue non prévue : \(language)")
        #expect(PDFExportView.hourFormatLabel(decimal: decimal, format: .pdf)
            == (decimal ? strings.decimal : strings.standard))
    }

    @Test("Rapport PDF (français, France) : « 8h30 » et « 8,50 h »")
    func pdfFrenchReportStrings() throws {
        let fr = try bundle("fr")
        let locale = PDFService.reportLocale(language: "fr", region: Locale.Region("FR"))
        // Même formateur que PDFService.formatHours, avec la langue et la région fixées.
        let standard = HoursFormatter(useDecimalHours: false, locale: locale, bundle: fr).string(hours: 8.5)
        let decimal = HoursFormatter(useDecimalHours: true, locale: locale, bundle: fr).string(hours: 8.5)
        #expect(standard == "8h30")
        #expect(decimal == "8,50 h")
        let standardFormat = fr.localizedString(forKey: "export.hourFormat.standard", value: nil, table: nil)
        let decimalFormat = fr.localizedString(forKey: "export.hourFormat.decimal", value: nil, table: nil)
        #expect(String(format: standardFormat, standard) == "Standard (8h30)")
        #expect(String(format: decimalFormat, decimal) == "Décimal (8,50 h)")
    }

    @Test("Rapport CSV : l'exemple figure tel quel dans le fichier", arguments: [false, true])
    func csvReportExample(decimal: Bool) throws {
        let workDay = WorkDay(date: Date(timeIntervalSince1970: 1_780_000_000), totalHours: 8.5, overtimeSeconds: 0, type: .work)
        let csv = CSVService.shared.generateDetailedExport(workDays: [workDay], useDecimalHours: decimal)
        let example = decimal ? "8.50" : "8h30"
        #expect(csv.contains(";\(example);"))
        let key = decimal ? "export.hourFormat.decimal" : "export.hourFormat.standard"
        #expect(PDFExportView.hourFormatLabel(decimal: decimal, format: .csv) == key.localized(example))
    }

    // MARK: - Diagnostics : résultat du recalcul

    private func recalculateText(_ language: String, examined: Int, updated: Int) throws -> String {
        DiagnosticsView.recalculateResultText(
            examined: examined, updated: updated,
            before: "B", after: "A", difference: "D",
            bundle: try bundle(language), locale: Locale(identifier: language)
        )
    }

    @Test("Recalcul (français) : singulier, pluriel et espace avant les deux-points")
    func recalculateFrench() throws {
        let one = try recalculateText("fr", examined: 1, updated: 1)
        #expect(one.contains("1 entrée traitée"))
        #expect(one.contains("• 1 modifiée"))
        #expect(one.contains("• 0 inchangée"))

        let many = try recalculateText("fr", examined: 42, updated: 1)
        #expect(many == "42 entrées traitées\n• 1 modifiée\n• 41 inchangées\n\nHeures supp. avant : B\nHeures supp. après : A\nDifférence : D")
    }

    @Test("Recalcul (anglais et allemand) : singulier et pluriel", arguments: [
        ("en", "1 entry processed", "3 entries processed"),
        ("de", "1 Eintrag verarbeitet", "3 Einträge verarbeitet"),
        ("de-CH", "1 Eintrag verarbeitet", "3 Einträge verarbeitet")
    ])
    func recalculateOtherLanguages(language: String, one: String, other: String) throws {
        #expect(try recalculateText(language, examined: 1, updated: 0).hasPrefix(one + "\n"))
        #expect(try recalculateText(language, examined: 3, updated: 2).hasPrefix(other + "\n"))
    }
}
