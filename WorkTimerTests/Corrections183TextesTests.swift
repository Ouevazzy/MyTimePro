//
//  Corrections183TextesTests.swift
//  WorkTimerTests
//
//  Textes corrigés en 1.8.3 : solde annoncé par Siri, exemples du format des
//  heures à l'export, pluriels du recalcul dans Diagnostics.
//

import Foundation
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

    @Test("Siri : un solde qui s'arrondit à 0 minute donne le message « à zéro »", arguments: [20, -20, 29, -29, 0])
    func siriZeroUsesRoundedMinutes(seconds: Int) {
        #expect(GetOvertimeIntent.message(overtimeSeconds: seconds, duration: "X")
            == "siri.dialog.overtime.zero".localized)
    }

    @Test("Siri : le sens suit la valeur arrondie à la minute")
    func siriSignFollowsRoundedValue() {
        #expect(GetOvertimeIntent.message(overtimeSeconds: 40, duration: "X")
            == "siri.dialog.overtime.positive".localized("X"))
        #expect(GetOvertimeIntent.message(overtimeSeconds: -3600, duration: "X")
            == "siri.dialog.overtime.negative".localized("X"))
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

    @Test("Rapport PDF : l'exemple vient du formateur du rapport", arguments: [false, true])
    func pdfReportExample(decimal: Bool) {
        let example = PDFService.shared.formatHours(8.5, useDecimal: decimal)
        let key = decimal ? "export.hourFormat.decimal" : "export.hourFormat.standard"
        #expect(PDFExportView.hourFormatLabel(decimal: decimal, format: .pdf) == key.localized(example))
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
