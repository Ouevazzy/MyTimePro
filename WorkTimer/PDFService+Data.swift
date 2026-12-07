//
//  PDFService+Data.swift
//  WorkTimer
//
//  Préparation des données et formatage pour les rapports PDF.
//

import Foundation
import UIKit

extension PDFService {
    // MARK: - Data Processing
    
    func getColorForWorkDayType(_ type: WorkDayType, theme: PDFTheme) -> UIColor {
        switch type {
        case .work:
            return theme.primaryColor
        case .vacation, .halfDayVacation:
            return theme.secondaryColor
        case .sickLeave:
            return theme.negativeColor
        case .compensatory:
            return theme.accentColor
        default:
            return theme.textColor
        }
    }
    
    func getColorForIndex(_ index: Int, _ count: Int, theme: PDFTheme) -> UIColor {
        let colors: [UIColor] = [
            theme.primaryColor,
            theme.secondaryColor,
            theme.accentColor,
            theme.negativeColor,
            theme.primaryColor.withAlphaComponent(0.7),
            theme.secondaryColor.withAlphaComponent(0.7),
            theme.accentColor.withAlphaComponent(0.7)
        ]
        
        return colors[index % colors.count]
    }
    
    func calculateStats(_ workDays: [WorkDay], for date: Date = Date(), useDecimalHours: Bool = UserSettings.shared.useDecimalHours, vacationHistory: [WorkDay]? = nil, vacationSettings: VacationSettingsSnapshot? = nil) -> PDFStats {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: date)
        
        let yearWorkDays = workDays.filter { calendar.component(.year, from: $0.date) == year }
        
        // Même règle que les autres écrans : le travail et les anciennes formations.
        let workDaysCount = Set(
            yearWorkDays
                .filter { $0.type.countsAsWorkedTime }
                .map { calendar.startOfDay(for: $0.date) }
        ).count
        let vacationDays = yearWorkDays.reduce(0.0) { total, day in
            if day.type == .vacation {
                return total + 1
            } else if day.type == .halfDayVacation {
                return total + 0.5
            }
            return total
        }
        let sickDays = yearWorkDays.filter { $0.type == .sickLeave }.count
        
        var totalHours: Double = 0
        var totalOvertime: Int = 0
        let totalBonus = yearWorkDays.reduce(0.0) { $0 + $1.bonusAmount }
        
        for day in yearWorkDays {
            if day.type.countsAsWorkedTime {
                totalHours += day.totalHours
            }
            totalOvertime += day.overtimeSeconds
        }
        
        let averageDailyHours = workDaysCount > 0 ? totalHours / Double(workDaysCount) : 0
        
        // Solde des congés avec report : l'historique des congés (vacationHistory)
        // et les réglages figés avant l'export, sans relire UserSettings ici.
        let settings = vacationSettings ?? .current(calendar: calendar)
        let ledger = VacationLedger(workDays: vacationHistory ?? workDays, settings: settings, calendar: calendar)
            .stats(for: year)
        
        // Pour l'année de début, les droits sont 0 (tout est dans le solde initial / carryIn)
        let annualForDisplay = (year == settings.startYear) ? 0 : settings.annualDays
        let vacationStats = (used: ledger.used, remaining: ledger.remaining, carryIn: ledger.carryIn, annual: annualForDisplay)
        
        return PDFStats(
            workDays: workDaysCount,
            vacationDays: vacationDays,
            sickDays: sickDays,
            totalHours: totalHours,
            formattedTotalHours: formatHours(totalHours, useDecimal: useDecimalHours),
            overtimeSeconds: totalOvertime,
            formattedOvertimeHours: formatSeconds(totalOvertime, useDecimal: useDecimalHours),
            totalBonus: totalBonus,
            averageDailyHours: averageDailyHours,
            vacationStats: vacationStats
        )
    }
    
    func getMonthlyHoursData(workDays: [WorkDay]) -> [MonthData] {
        let calendar = Calendar.current
        let dateFormatter = DateFormatter()
        dateFormatter.locale = reportLocale
        dateFormatter.dateFormat = "MMM"
        
        var monthlyHours: [Int: Double] = [:]
        
        for workDay in workDays where workDay.type.countsAsWorkedTime {
            let month = calendar.component(.month, from: workDay.date)
            monthlyHours[month, default: 0] += workDay.totalHours
        }
        
        var result: [MonthData] = []
        
        for month in 1...12 {
            let date = calendar.date(from: DateComponents(year: 2023, month: month, day: 1))!
            result.append(MonthData(
                month: month,
                name: dateFormatter.string(from: date),
                shortName: dateFormatter.string(from: date),
                hours: monthlyHours[month, default: 0],
                overtime: 0
            ))
        }
        
        return result
    }
    
    func getMonthlyOvertimeData(workDays: [WorkDay]) -> [MonthData] {
        let calendar = Calendar.current
        let dateFormatter = DateFormatter()
        dateFormatter.locale = reportLocale
        dateFormatter.dateFormat = "MMM"
        
        var monthlyOvertime: [Int: Double] = [:]
        
        for workDay in workDays {
            let month = calendar.component(.month, from: workDay.date)
            monthlyOvertime[month, default: 0] += Double(workDay.overtimeSeconds) / 3600.0
        }
        
        var result: [MonthData] = []
        
        for month in 1...12 {
            let date = calendar.date(from: DateComponents(year: 2023, month: month, day: 1))!
            result.append(MonthData(
                month: month,
                name: dateFormatter.string(from: date),
                shortName: dateFormatter.string(from: date),
                hours: 0,
                overtime: monthlyOvertime[month, default: 0]
            ))
        }
        
        return result
    }
    
    func getWorkTypeDistribution(workDays: [WorkDay]) -> [TypeDistribution] {
        var typeCount: [WorkDayType: Int] = [:]
        
        let activeWorkDays = workDays
        
        for workDay in activeWorkDays {
            typeCount[workDay.type, default: 0] += 1
        }
        
        let totalDays = activeWorkDays.count
        
        var result: [TypeDistribution] = []
        
        for (type, count) in typeCount where count > 0 {
            result.append(TypeDistribution(
                type: type,
                name: type.localizedName,
                count: count,
                percentage: Double(count) / Double(totalDays)
            ))
        }
        
        return result.sorted { $0.count > $1.count }
    }
    
    // MARK: - Formatting Utils

    /// Langue de l'app (textes, noms de mois) et région du téléphone (séparateur
    /// décimal, ordre des dates), comme dans l'app : « fr » en Suisse donne fr_CH.
    var reportLocale: Locale {
        Self.reportLocale(language: Bundle.main.preferredLocalizations.first ?? "fr", region: Locale.current.region)
    }

    static func reportLocale(language identifier: String, region: Locale.Region?) -> Locale {
        let language = Locale.Language(identifier: identifier)
        return Locale(languageCode: language.languageCode, script: language.script, languageRegion: region ?? language.region)
    }

    /// Singulier ou pluriel, une clé par forme comme ailleurs dans l'app.
    /// Français : 0 et 1 (partie entière) au singulier, « 0 jour », « 1,5 jour ».
    /// Anglais et allemand : seulement 1 écrit sans décimale, « 1 day » mais « 1.0 days ».
    static func usesSingular(_ value: Double, showsDecimals: Bool, locale: Locale) -> Bool {
        if locale.language.languageCode == .french {
            return abs(value) < 2
        }
        return !showsDecimals && value == 1
    }

    /// « 1 jour » / « 3 jours » dans la langue de l'app.
    func daysText(_ count: Int) -> String {
        let key = Self.usesSingular(Double(count), showsDecimals: false, locale: reportLocale) ? "pdf.days.one" : "pdf.days.other"
        return key.localized(count)
    }

    /// « 0,5 jour » / « 12,5 jours », une décimale, nombre selon la locale du rapport.
    func decimalDaysText(_ days: Double) -> String {
        let locale = reportLocale
        let key = Self.usesSingular(days, showsDecimals: true, locale: locale) ? "pdf.days.decimal.one" : "pdf.days.decimal"
        return String(format: key.localized, locale: locale, days)
    }

    /// Montant dans la devise du téléphone, écrit selon la locale du rapport.
    func currencyText(_ amount: Double) -> String {
        amount.formatted(.currency(code: Locale.current.currency?.identifier ?? "EUR")
            .precision(.fractionLength(0...2))
            .locale(reportLocale))
    }
    
    func formatMonth(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = reportLocale
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: date).capitalized
    }
    
    func monthName(month: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = reportLocale
        return formatter.monthSymbols[month - 1].capitalized
    }
    
    /// Formate des heures en utilisant le paramètre du thème
    func formatHours(_ hours: Double, useDecimal: Bool) -> String {
        HoursFormatter(useDecimalHours: useDecimal, locale: reportLocale).string(hours: hours)
    }
    
    /// Formate des secondes en utilisant le paramètre du thème
    func formatSeconds(_ seconds: Int, useDecimal: Bool) -> String {
        HoursFormatter(useDecimalHours: useDecimal, locale: reportLocale).string(seconds: seconds)
    }
    
    // MARK: - Supporting Structs
    
    struct MonthData {
        let month: Int
        let name: String
        let shortName: String
        let hours: Double
        let overtime: Double
    }
    
    struct TypeDistribution {
        let type: WorkDayType
        let name: String
        let count: Int
        let percentage: Double
    }
}
