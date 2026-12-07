//
//  SiriQuickAddIntent.swift
//  WorkTimer
//
//  Intention Siri d'ajout rapide d'une journée et son type.
//

import Foundation
import AppIntents

// MARK: - Quick Actions Intent

struct QuickAddWorkDayIntent: AppIntent {
    static var title: LocalizedStringResource = "siri.intent.quickAdd.title"
    static var description = IntentDescription("intent.quickAdd.description")

    static var parameterSummary: some ParameterSummary {
        Summary("siri.intent.quickAdd.summary \(\.$dayType)")
    }
    
    @Parameter(title: "siri.intent.quickAdd.dayType")
    var dayType: WorkDayTypeIntentValue?
    
    static var supportedModes: IntentModes { .foreground(.immediate) }
    
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard await SiriProAccess.isAllowed() else {
            return .result(dialog: "\(SiriProAccess.requiredDialog)")
        }

        let type = dayType?.workDayType.rawValue ?? WorkDayType.work.rawValue
        PendingSiriAction.quickAdd.record(type)
        
        return .result(dialog: "\("siri.dialog.quickAdd".localized)")
    }
}

// MARK: - Work Day Type Enum

enum WorkDayTypeIntentValue: String, AppEnum {
    case work
    case vacation
    case halfDayVacation
    case sickLeave
    case holiday
    case compensatory

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "siri.intent.workDayType.title"

    static var caseDisplayRepresentations: [WorkDayTypeIntentValue: DisplayRepresentation] = [
        .work: "workDayType.work",
        .vacation: "workDayType.vacation",
        .halfDayVacation: "workDayType.halfDayVacation",
        .sickLeave: "workDayType.sickLeave",
        .holiday: "workDayType.holiday",
        .compensatory: "workDayType.compensatory"
    ]

    var workDayType: WorkDayType {
        switch self {
        case .work:
            return .work
        case .vacation:
            return .vacation
        case .halfDayVacation:
            return .halfDayVacation
        case .sickLeave:
            return .sickLeave
        case .holiday:
            return .holiday
        case .compensatory:
            return .compensatory
        }
    }
}
