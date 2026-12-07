//
//  SiriTimerIntents.swift
//  WorkTimer
//
//  Intentions Siri du chronomètre : arrivée et départ.
//

import Foundation
import AppIntents

// MARK: - Log Arrival Intent

struct LogArrivalIntent: AppIntent {
    static var title: LocalizedStringResource = "siri.intent.arrival.title"
    static var description = IntentDescription("intent.arrival.description")

    static var supportedModes: IntentModes { .foreground(.immediate) }
    
    /// Gratuit, comme le chrono du widget, du Centre de contrôle et du bouton Action.
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let now = Date()
        let timeString = now.formatted(.dateTime.hour().minute())

        // Démarre le chronomètre en direct (consommé par l'app au premier plan).
        PendingSiriAction.startTimer.record(now.timeIntervalSince1970)

        return .result(dialog: "\("siri.dialog.arrival".localized(timeString))")
    }
}

// MARK: - Log Departure Intent

struct LogDepartureIntent: AppIntent {
    static var title: LocalizedStringResource = "siri.intent.departure.title"
    static var description = IntentDescription("intent.departure.description")

    static var supportedModes: IntentModes { .foreground(.immediate) }
    
    /// Gratuit, comme le chrono du widget, du Centre de contrôle et du bouton Action.
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let now = Date()
        let timeString = now.formatted(.dateTime.hour().minute())

        // Arrête le chronomètre en direct et enregistre la session (consommé par l'app).
        PendingSiriAction.stopTimer.record(now.timeIntervalSince1970)

        return .result(dialog: "\("siri.dialog.departure".localized(timeString))")
    }
}
