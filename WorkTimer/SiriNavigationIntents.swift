//
//  SiriNavigationIntents.swift
//  WorkTimer
//
//  Intentions Siri de navigation : écran de l'app, date ou date prédéfinie du calendrier.
//

import Foundation
import AppIntents

// MARK: - Open Destination Intent

struct OpenWorkTimerDestinationIntent: AppIntent {
    static var title: LocalizedStringResource = "siri.intent.openDestination.title"
    static var description = IntentDescription("intent.openDestination.description")
    static var supportedModes: IntentModes { .foreground(.immediate) }

    static var parameterSummary: some ParameterSummary {
        Summary("siri.intent.openDestination.summary \(\.$destination)")
    }

    @Parameter(title: "siri.intent.openDestination.destination", default: .calendar)
    var destination: WorkTimerDestinationIntentValue

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard await SiriProAccess.isAllowed() else {
            return .result(dialog: "\(SiriProAccess.requiredDialog)")
        }

        PendingSiriAction.openDestination.record(destination.rawValue)

        return .result(dialog: "\("siri.dialog.openDestination".localized(destination.localizedName))")
    }
}

// MARK: - Open Calendar Date Intent

struct OpenCalendarDateIntent: AppIntent {
    static var title: LocalizedStringResource = "siri.intent.openDate.title"
    static var description = IntentDescription("intent.openDate.description")
    static var supportedModes: IntentModes { .foreground(.immediate) }

    static var parameterSummary: some ParameterSummary {
        Summary("siri.intent.openDate.summary \(\.$date)")
    }

    @Parameter(title: "siri.intent.openDate.date", default: Date())
    var date: Date

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard await SiriProAccess.isAllowed() else {
            return .result(dialog: "\(SiriProAccess.requiredDialog)")
        }

        PendingSiriAction.openCalendarDate.record(date.timeIntervalSince1970)

        return .result(dialog: "\("siri.dialog.openDate".localized(date.formatted(date: .abbreviated, time: .omitted)))")
    }
}

// MARK: - Open Calendar Preset Intent

struct OpenCalendarPresetIntent: AppIntent {
    static var title: LocalizedStringResource = "siri.intent.openPresetDate.title"
    static var description = IntentDescription("intent.openPresetDate.description")
    static var supportedModes: IntentModes { .foreground(.immediate) }

    static var parameterSummary: some ParameterSummary {
        Summary("siri.intent.openPresetDate.summary \(\.$preset)")
    }

    @Parameter(title: "siri.intent.openPresetDate.preset", default: .today)
    var preset: CalendarDatePresetIntentValue

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard await SiriProAccess.isAllowed() else {
            return .result(dialog: "\(SiriProAccess.requiredDialog)")
        }

        let date = preset.date()
        PendingSiriAction.openCalendarDate.record(date.timeIntervalSince1970)

        return .result(dialog: "\("siri.dialog.openDatePreset".localized(preset.localizedName))")
    }
}

// MARK: - WorkTimer Destination Enum

enum WorkTimerDestinationIntentValue: String, AppEnum {
    case home
    case workDays
    case calendar
    case stats
    case settings

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "siri.intent.destination.title"

    static var caseDisplayRepresentations: [WorkTimerDestinationIntentValue: DisplayRepresentation] = [
        .home: "navigation.home",
        .workDays: "navigation.workDays",
        .calendar: "navigation.calendar",
        .stats: "navigation.stats",
        .settings: "navigation.settings"
    ]

    var localizedName: String {
        switch self {
        case .home:
            return "navigation.home".localized
        case .workDays:
            return "navigation.workDays".localized
        case .calendar:
            return "navigation.calendar".localized
        case .stats:
            return "navigation.stats".localized
        case .settings:
            return "navigation.settings".localized
        }
    }
}

// MARK: - Calendar Date Preset Enum

enum CalendarDatePresetIntentValue: String, AppEnum {
    case today
    case tomorrow
    case yesterday

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "siri.intent.datePreset.title"

    static var caseDisplayRepresentations: [CalendarDatePresetIntentValue: DisplayRepresentation] = [
        .today: "siri.intent.datePreset.today",
        .tomorrow: "siri.intent.datePreset.tomorrow",
        .yesterday: "siri.intent.datePreset.yesterday"
    ]

    var localizedName: String {
        switch self {
        case .today:
            return "siri.intent.datePreset.today".localized
        case .tomorrow:
            return "siri.intent.datePreset.tomorrow".localized
        case .yesterday:
            return "siri.intent.datePreset.yesterday".localized
        }
    }

    func date(relativeTo referenceDate: Date = Date(), calendar: Calendar = .autoupdatingCurrent) -> Date {
        let startOfDay = calendar.startOfDay(for: referenceDate)

        switch self {
        case .today:
            return startOfDay
        case .tomorrow:
            return calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? startOfDay
        case .yesterday:
            return calendar.date(byAdding: .day, value: -1, to: startOfDay) ?? startOfDay
        }
    }
}
