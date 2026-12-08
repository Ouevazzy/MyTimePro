//
//  SiriSummaryIntents.swift
//  WorkTimer
//
//  Intentions Siri de consultation : solde d'heures, congés, résumé de la semaine.
//

import Foundation
import AppIntents

// MARK: - Get Overtime Intent

struct GetOvertimeIntent: AppIntent {
    static var title: LocalizedStringResource = "siri.intent.overtime.title"
    static var description = IntentDescription("intent.overtime.description")
    
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard await SiriProAccess.isAllowed() else {
            return .result(dialog: "\(SiriProAccess.requiredDialog)")
        }

        // Solde cumulé (solde de départ + report des années précédentes), comme l'accueil.
        let overtimeSeconds = SiriSummaryProvider.currentSnapshot().overtimeSeconds

        // Formateur partagé, selon le réglage décimal ; le message indique déjà le sens.
        // Siri prononce la durée longue (« 12 heures et 30 minutes ») : « 12:30 »
        // serait lu comme une heure de la journée.
        let formatted = WorkTimeCalculations.formattedSecondsRounded(abs(overtimeSeconds))
        let spoken = WorkTimeCalculations.spokenSeconds(abs(overtimeSeconds))

        return .result(dialog: IntentDialog(
            full: "\(Self.message(overtimeSeconds: overtimeSeconds, duration: spoken))",
            supporting: "\(Self.message(overtimeSeconds: overtimeSeconds, duration: formatted))"
        ))
    }

    /// Phrase du solde. Le sens suit la valeur arrondie à la minute, comme la durée
    /// annoncée : +20 s s'affiche « 0h00 », c'est donc le message « solde à zéro »
    /// et non « 0 minute d'avance ».
    static func message(overtimeSeconds: Int, duration: String) -> String {
        let minutes = HoursFormatter.roundedMinutes(seconds: Double(overtimeSeconds))
        if minutes > 0 {
            return "siri.dialog.overtime.positive".localized(duration)
        } else if minutes < 0 {
            return "siri.dialog.overtime.negative".localized(duration)
        }
        return "siri.dialog.overtime.zero".localized
    }
}

// MARK: - Get Vacation Balance Intent

struct GetVacationBalanceIntent: AppIntent {
    static var title: LocalizedStringResource = "siri.intent.vacation.title"
    static var description = IntentDescription("intent.vacation.description")
    
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard await SiriProAccess.isAllowed() else {
            return .result(dialog: "\(SiriProAccess.requiredDialog)")
        }

        let balance = SiriSummaryProvider.currentSnapshot().vacationBalance
        
        // « 1 jour », « 2,5 jours » : décimale seulement si nécessaire (F82).
        let formatted = balance.formatted(.number.precision(.fractionLength(0...1)))
        
        let message: String
        if balance > 10 {
            message = "siri.dialog.vacation.high".localized(formatted)
        } else if balance > 0 {
            let key = SiriVacationPlural.usesSingular(balance)
                ? "siri.dialog.vacation.available.one"
                : "siri.dialog.vacation.available"
            message = key.localized(formatted)
        } else {
            message = "siri.dialog.vacation.none".localized
        }
        
        return .result(dialog: "\(message)")
    }
}

// MARK: - Weekly Summary Intent (iOS 26 Enhanced)

struct GetWeeklySummaryIntent: AppIntent {
    static var title: LocalizedStringResource = "siri.intent.weeklySummary.title"
    static var description = IntentDescription("intent.weeklySummary.description")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard await SiriProAccess.isAllowed() else {
            return .result(dialog: "\(SiriProAccess.requiredDialog)")
        }

        let snapshot = SiriSummaryProvider.currentSnapshot()
        let overtimeSeconds = snapshot.overtimeSeconds
        let vacationBalance = snapshot.vacationBalance
        let weeklyHours = snapshot.weeklyHours

        let overtimeFormatted = WorkTimeCalculations.formattedSignedSecondsRounded(overtimeSeconds)
        // Version prononcée : durée longue avec son signe (voir GetOvertimeIntent).
        let overtimeSpoken = WorkTimeCalculations.spokenSignedSeconds(overtimeSeconds)

        let weeklyFormatted = weeklyHours.formatted(.number.precision(.fractionLength(1)))
        let vacationFormatted = vacationBalance.formatted(.number.precision(.fractionLength(0...1)))
        let summaryKey = SiriVacationPlural.usesSingular(vacationBalance)
            ? "siri.dialog.weeklySummary.one"
            : "siri.dialog.weeklySummary"
        let message = summaryKey.localized(weeklyFormatted, overtimeFormatted, vacationFormatted)
        let spokenMessage = summaryKey.localized(weeklyFormatted, overtimeSpoken, vacationFormatted)

        return .result(dialog: IntentDialog(full: "\(spokenMessage)", supporting: "\(message)"))
    }
}

// MARK: - Pluriel des jours de congés

/// Singulier ou pluriel des jours de congés dits par Siri, selon la langue de l'app
/// (même règle que les réglages et le PDF : « 1,5 jour » en français, « 1.5 days » en anglais).
enum SiriVacationPlural {
    static func usesSingular(_ days: Double, locale: Locale = SettingsPlural.appLanguage) -> Bool {
        // Valeur telle qu'affichée (une décimale au plus).
        let displayed = (days * 10).rounded() / 10
        let showsDecimals = displayed != displayed.rounded()
        return PDFService.usesSingular(displayed, showsDecimals: showsDecimals, locale: locale)
    }
}
