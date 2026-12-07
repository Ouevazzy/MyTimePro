//
//  ExportReportTests.swift
//  WorkTimerTests
//
//  Report des congés en un passage, locale et pluriels du rapport PDF.
//

import Foundation
import Testing
@testable import WorkTimer

@Suite("Rapport PDF")
struct ExportReportTests {
    private func vacation(_ year: Int, _ month: Int, _ day: Int, half: Bool = false, deleted: Bool = false) -> WorkDay {
        let date = Calendar.current.date(from: DateComponents(year: year, month: month, day: day))!
        let entry = WorkDay(date: date, breakDuration: 0, type: half ? .halfDayVacation : .vacation)
        entry.isDeleted = deleted
        return entry
    }

    @Test("Report des congés cumulé année par année")
    func ledger() {
        var days = [vacation(2023, 3, 1), vacation(2023, 3, 2)]
        days += (1...12).map { vacation(2024, 6, $0) }
        days += (1...5).map { vacation(2025, 7, $0) } + [vacation(2025, 8, 1, half: true)]
        days += (1...3).map { vacation(2026, 2, $0) } + [vacation(2026, 2, 10, deleted: true)]
        days.append(WorkDay(date: Calendar.current.date(from: DateComponents(year: 2026, month: 2, day: 11))!,
                            breakDuration: 0, type: .sickLeave))

        let settings = VacationSettingsSnapshot(startYear: 2024, initialDays: 10, annualDays: 25)
        let ledger = VacationLedger(workDays: days, settings: settings)
        let years = ledger.years(2023...2026)

        #expect(years.map(\.carryIn) == [10, 10, 0, 19.5])
        #expect(years.map(\.entitlement) == [0, 0, 25, 25])
        #expect(years.map(\.used) == [2, 12, 5.5, 3])
        #expect(years.map(\.remaining) == [8, 0, 19.5, 41.5])
        #expect(years.map(\.isStartYear) == [false, true, false, false])
        #expect(ledger.stats(for: 2026) == years[3])
        #expect(ledger.stats(for: 2025).carryIn == 0)
    }

    @Test("Locale du rapport : langue de l'app, région du téléphone")
    func reportLocale() {
        let swissFrench = PDFService.reportLocale(language: "fr", region: Locale.Region("CH"))
        #expect(swissFrench.language.languageCode == .french)
        #expect(swissFrench.region == Locale.Region("CH"))

        let swissGerman = PDFService.reportLocale(language: "de-CH", region: nil)
        #expect(swissGerman.language.languageCode == .german)
        #expect(swissGerman.region == Locale.Region("CH"))

        let englishInSwitzerland = PDFService.reportLocale(language: "en", region: Locale.Region("CH"))
        #expect((7.5).decimalText(2, locale: englishInSwitzerland) == "7.50")
    }

    @Test("Pluriels du rapport selon la langue")
    func plurals() {
        let french = Locale(identifier: "fr_CH")
        #expect(PDFService.usesSingular(0, showsDecimals: false, locale: french))
        #expect(PDFService.usesSingular(1, showsDecimals: false, locale: french))
        #expect(PDFService.usesSingular(1.5, showsDecimals: true, locale: french))
        #expect(!PDFService.usesSingular(2, showsDecimals: false, locale: french))

        for identifier in ["en_CH", "de_CH"] {
            let locale = Locale(identifier: identifier)
            #expect(PDFService.usesSingular(1, showsDecimals: false, locale: locale))
            #expect(!PDFService.usesSingular(0, showsDecimals: false, locale: locale))
            #expect(!PDFService.usesSingular(1, showsDecimals: true, locale: locale))
            #expect(!PDFService.usesSingular(0.5, showsDecimals: true, locale: locale))
        }
    }
}
