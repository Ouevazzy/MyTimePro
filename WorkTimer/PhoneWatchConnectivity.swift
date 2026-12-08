//
//  PhoneWatchConnectivity.swift
//  WorkTimer
//
//  Pont WatchConnectivity côté iPhone : reçoit les commandes de la montre
//  (chrono, création de journée) et lui pousse un résumé à jour.
//
//  Les messages sont de simples dictionnaires [String: Any] (clés partagées
//  avec la montre) pour éviter de dupliquer des types Codable entre modules.
//

import Foundation
import SwiftData
import WatchConnectivity

/// Clés de protocole partagées avec la montre (doivent rester identiques des deux côtés).
enum WatchKeys {
    static let command = "cmd"            // start | pause | resume | stop | createDay
    static let date = "date"              // TI1970 (début de journée)
    static let start = "start"            // TI1970
    static let end = "end"                // TI1970
    static let breakSeconds = "break"     // secondes
    static let type = "type"              // WorkDayType.rawValue
    static let bonus = "bonus"            // Double
    /// Commandes du chrono envoyées avant celle-ci par transferUserInfo et pas encore
    /// confirmées : l'iPhone les traite d'abord, dans l'ordre (doublons écartés).
    static let precedingCommands = "preceding"

    // Résumé poussé vers la montre
    static let overtimeSeconds = "overtimeSeconds"
    // Clés du résumé de la semaine : définies dans WatchWeeklySummary, partagé avec la montre.
    static let weeklyHours = WatchWeeklySummary.Keys.weeklyHours
    /// Moment du calcul du résumé : « cette semaine » ne vaut que pour sa semaine.
    static let summaryDate = WatchWeeklySummary.Keys.summaryDate
    static let sentAt = WatchWeeklySummary.Keys.sentAt
    static let vacationBalance = "vacationBalance"
    static let timerActive = "timerActive"
    static let timerStart = "timerStart"
    static let timerPaused = "timerPaused"
    static let timerPausedAccumulated = "timerPausedAccumulated"
    static let timerPauseStartedAt = "timerPauseStartedAt"
    static let useDecimalHours = "useDecimalHours"
    static let currencyCode = "currencyCode"
    static let hourlyRate = "hourlyRate"
    // Dernières heures saisies, proposées par la montre à l'ajout d'une journée
    static let lastStartMinutes = "lastStartMinutes"  // Int, minutes depuis minuit
    static let lastEndMinutes = "lastEndMinutes"      // Int, minutes depuis minuit
    static let lastBreakSeconds = "lastBreakSeconds"  // Double, secondes
}

final class PhoneWatchConnectivity: NSObject, WCSessionDelegate {
    static let shared = PhoneWatchConnectivity()

    /// Identifiants des derniers messages traités (chrono et journées). Une même
    /// commande peut arriver deux fois : par message direct, puis par
    /// transferUserInfo quand la montre n'a pas reçu la réponse.
    static let processedIDsKey = "watch.processedMessageIDs"
    static let processedIDsLimit = 100
    /// Commandes du chrono écartées une première fois (session différente) : un
    /// doublon encore écarté ne remplace plus la dernière commande attendue par la montre.
    static let discardedIDsKey = "watch.discardedTimerCommandIDs"

    private var modelContext: ModelContext?
    private var calendar: Calendar = .current
    private let defaults: UserDefaults = .standard
    private var isActivationRequested = false
    /// Messages reçus avant que le contexte soit prêt, traités dès start(context:).
    private var pendingMessages: [(message: [String: Any], reply: (([String: Any]) -> Void)?)] = []

    private override init() { super.init() }

    /// À appeler dès application(_:didFinishLaunchingWithOptions:), une fois le
    /// container prêt : un réveil en arrière-plan par la montre ne crée pas de scène.
    /// Idempotent : un second appel ne réactive pas la session.
    @MainActor
    func start(context: ModelContext) {
        self.modelContext = context
        activateSessionIfNeeded()

        let waiting = pendingMessages
        pendingMessages.removeAll()
        for item in waiting {
            process(item.message, in: context, reply: item.reply)
        }
    }

    @MainActor
    private func activateSessionIfNeeded() {
        guard WCSession.isSupported(), !isActivationRequested else { return }
        isActivationRequested = true
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    // MARK: - Résumé → montre

    @MainActor
    func pushSummary() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }

        let payload = Self.summaryPayload(
            snapshot: SiriShortcutsHelper.shared.cachedSummarySnapshot(),
            timer: TimerManager.shared,
            settings: UserSettings.shared,
            lastTimerCommandID: UserDefaults.standard.string(forKey: "watch.lastTimerCommandID")
        )
        try? session.updateApplicationContext(payload)
    }

    /// Contexte envoyé à la montre : résumé en cache, état du chrono et réglages utiles.
    /// Sans effet de bord, pour être testé sans session WatchConnectivity.
    @MainActor
    static func summaryPayload(
        snapshot: SiriSummarySnapshot,
        timer: TimerManager,
        settings: UserSettings,
        lastTimerCommandID: String?,
        currencyCode: String = Locale.current.currency?.identifier ?? "EUR",
        now: Date = Date()
    ) -> [String: Any] {
        var payload: [String: Any] = [
            WatchKeys.overtimeSeconds: snapshot.overtimeSeconds,
            WatchKeys.weeklyHours: snapshot.weeklyHours,
            WatchKeys.vacationBalance: snapshot.vacationBalance,
            WatchKeys.timerActive: timer.isActive,
            WatchKeys.timerPaused: timer.state == .paused,
            WatchKeys.timerPausedAccumulated: timer.pausedAccumulated,
            WatchKeys.useDecimalHours: settings.useDecimalHours,
            WatchKeys.hourlyRate: settings.hourlyRate(for: now),
            WatchKeys.currencyCode: currencyCode
        ]
        payload.merge(lastTimesContext(from: settings)) { _, new in new }
        payload[WatchKeys.timerStart] = timer.startDate?.timeIntervalSince1970 ?? 0
        payload[WatchKeys.timerPauseStartedAt] = timer.pauseStartedAt?.timeIntervalSince1970 ?? 0
        // Rend chaque contexte unique : si un arrêt est refusé, la montre doit
        // recevoir l'état inchangé pour annuler son affichage optimiste.
        payload[WatchKeys.sentAt] = now.timeIntervalSince1970
        // Le cache peut dater de la semaine passée (app réveillée en arrière-plan le lundi) :
        // la montre se fie à la date du calcul, pas à celle de l'envoi.
        if let computedAt = snapshot.computedAt {
            payload[WatchKeys.summaryDate] = computedAt.timeIntervalSince1970
        } else {
            // Cache sans date (écrit par une version précédente) : les heures pourraient
            // être celles de la semaine passée. La montre garde sa propre valeur datée.
            payload[WatchKeys.weeklyHours] = nil
        }
        payload["lastTimerCommandID"] = lastTimerCommandID
        return payload
    }

    /// Dernières heures saisies (début, fin, pause) pour pré-remplir l'ajout d'une
    /// journée sur la montre. Les heures partent en minutes depuis minuit : la date
    /// enregistrée avec elles n'a pas de sens pour la montre.
    static func lastTimesContext(from settings: UserSettings, calendar: Calendar = .current) -> [String: Any] {
        lastTimesContext(
            start: settings.lastStartTime,
            end: settings.lastEndTime,
            breakDuration: settings.lastBreakDuration,
            calendar: calendar
        )
    }

    static func lastTimesContext(start: Date, end: Date, breakDuration: TimeInterval, calendar: Calendar = .current) -> [String: Any] {
        [
            WatchKeys.lastStartMinutes: minutesSinceMidnight(start, calendar: calendar),
            WatchKeys.lastEndMinutes: minutesSinceMidnight(end, calendar: calendar),
            WatchKeys.lastBreakSeconds: max(0, breakDuration)
        ]
    }

    private static func minutesSinceMidnight(_ date: Date, calendar: Calendar) -> Int {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    // MARK: - Commandes ← montre

    /// Point d'entrée des deux transports : message direct (avec `reply`) et
    /// transferUserInfo (sans réponse).
    private func handle(_ message: [String: Any], reply: (([String: Any]) -> Void)? = nil) {
        Task { @MainActor in
            guard let context = modelContext else {
                // Session activée avant le contexte : le message attend en file.
                pendingMessages.append((message, reply))
                return
            }
            process(message, in: context, reply: reply)
        }
    }

    /// Traitement commun aux deux transports. Un message direct reçoit le résultat
    /// par `reply` ; une journée reçue par transferUserInfo est confirmée par
    /// `sendUserInfo`.
    @MainActor
    func process(
        _ message: [String: Any],
        in context: ModelContext,
        reply: (([String: Any]) -> Void)?,
        sendUserInfo: ([String: Any]) -> Void = { _ = WCSession.default.transferUserInfo($0) }
    ) {
        guard message[WatchKeys.command] is String else {
            reply?(["ok": false])
            return
        }
        let response = receive(message, in: context)
        if let reply {
            reply(response)
        } else if response["submissionID"] != nil {
            sendUserInfo(response)
        }
        SiriSummaryCacheService().refresh(using: context)
        pushSummary()
    }

    /// Applique un message de la montre et renvoie la réponse à lui transmettre.
    /// Un message déjà traité (même identifiant) n'est pas réappliqué.
    @MainActor
    @discardableResult
    func receive(_ message: [String: Any], in context: ModelContext) -> [String: Any] {
        guard let command = message[WatchKeys.command] as? String else { return ["ok": false] }
        let messageID = message["timerCommandID"] as? String ?? message["submissionID"] as? String
        let alreadyProcessed = messageID.map { wasProcessed($0) } ?? false

        if command == "createDay", let id = message["submissionID"] as? String {
            // Une journée refusée n'est pas mémorisée : un nouvel envoi peut réussir.
            let saved = alreadyProcessed || applyCreateDay(message, in: context)
            if saved { markProcessed(id) }
            return ["submissionID": id, "saved": saved]
        }

        // Un message direct peut arriver avant des commandes plus anciennes encore en
        // attente sur transferUserInfo : la montre les joint, elles passent d'abord.
        if let preceding = message[WatchKeys.precedingCommands] as? [[String: Any]] {
            for earlier in preceding where earlier["timerCommandID"] is String {
                receive(earlier, in: context)
            }
        }

        guard !alreadyProcessed else { return ["ok": true] }
        // Une commande écartée (autre session ou chrono arrêté) n'est pas mémorisée
        // comme traitée : un renvoi arrivé après la commande qui la précède doit
        // encore s'appliquer.
        let applied = apply(command, message: message, in: context)
        if applied, let messageID { markProcessed(messageID) }
        // Seulement pour une commande nouvelle : un doublon tardif ne doit pas
        // remplacer l'identifiant de la dernière commande attendue par la montre.
        if let id = message["timerCommandID"] as? String,
           applied || !wasProcessed(id, key: Self.discardedIDsKey) {
            defaults.set(id, forKey: "watch.lastTimerCommandID")
            if !applied { markProcessed(id, key: Self.discardedIDsKey) }
        }
        return ["ok": true]
    }

    @MainActor
    private func wasProcessed(_ id: String, key: String = PhoneWatchConnectivity.processedIDsKey) -> Bool {
        (defaults.stringArray(forKey: key) ?? []).contains(id)
    }

    @MainActor
    private func markProcessed(_ id: String, key: String = PhoneWatchConnectivity.processedIDsKey) {
        var ids = defaults.stringArray(forKey: key) ?? []
        guard !ids.contains(id) else { return }
        ids.append(id)
        if ids.count > Self.processedIDsLimit {
            ids.removeFirst(ids.count - Self.processedIDsLimit)
        }
        defaults.set(ids, forKey: key)
    }

    /// Applique une commande de la montre. Séparé du transport pour être testé.
    /// - Returns: `false` si la commande du chrono vise une autre session que celle
    ///   en cours (ou un chrono arrêté) et a donc été écartée.
    @MainActor
    @discardableResult
    func apply(_ command: String, message: [String: Any], in context: ModelContext) -> Bool {
        let eventTime = (message[WatchKeys.end] as? Double).map(Date.init(timeIntervalSince1970:)) ?? Date()
        if command != "start", message["timerCommandID"] != nil,
           let start = message[WatchKeys.start] as? Double {
            guard let active = TimerManager.shared.startDate,
                  abs(active.timeIntervalSince1970 - start) < 0.001 else { return false }
        }
        switch command {
        case "start":
            let at = (message[WatchKeys.start] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date()
            if !TimerManager.shared.isActive { TimerManager.shared.start(at: at) }
        case "pause":
            TimerManager.shared.pause(at: eventTime)
        case "resume":
            TimerManager.shared.resume(at: eventTime)
        case "stop":
            let at = (message[WatchKeys.end] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date()
            TimerManager.shared.stopAndSave(in: context, at: at)
        case "createDay":
            applyCreateDay(message, in: context)
        default:
            break
        }
        return true
    }

    @MainActor
    @discardableResult
    private func applyCreateDay(_ message: [String: Any], in context: ModelContext) -> Bool {
        let typeRaw = message[WatchKeys.type] as? String ?? WorkDayType.work.rawValue
        let type = WorkDayType(rawValue: typeRaw) ?? .work
        let dayDate: Date = (message[WatchKeys.date] as? Double)
            .map { calendar.startOfDay(for: Date(timeIntervalSince1970: $0)) }
            ?? calendar.startOfDay(for: Date())

        let workDay = WorkDay(date: dayDate, type: type)

        if type.isWorkDay {
            guard let startTI = message[WatchKeys.start] as? Double,
                  let endTI = message[WatchKeys.end] as? Double else { return false }
            let start = Date(timeIntervalSince1970: startTI)
            let end = Date(timeIntervalSince1970: endTI)
            guard end > start else { return false }
            let breakSeconds = message[WatchKeys.breakSeconds] as? Double ?? 0
            workDay.updateData(startTime: start, endTime: end, breakDuration: breakSeconds)
            workDay.bonusAmount = max(0, message[WatchKeys.bonus] as? Double ?? 0)
        } else {
            workDay.updateData(startTime: nil, endTime: nil, breakDuration: 0)
        }

        // Un même message peut arriver deux fois (renvoi après un échec
        // d'envoi direct, double appui) : on n'ajoute pas une copie exacte.
        if isDuplicate(workDay, in: context) { return true }

        do {
            context.insert(workDay)
            try WorkDayRepository(modelContext: context, calendar: calendar)
                .save(touching: [dayDate])
            return true
        } catch {
            context.rollback()
            ErrorManager.shared.handle(error, context: "WatchCreateDay")
            return false
        }
    }

    /// Vrai si une entrée du même jour a déjà le même type et les mêmes heures.
    /// Plusieurs entrées différentes par jour restent permises.
    @MainActor
    private func isDuplicate(_ candidate: WorkDay, in context: ModelContext) -> Bool {
        let dayStart = calendar.startOfDay(for: candidate.date)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return false }
        let descriptor = FetchDescriptor<WorkDay>(
            predicate: #Predicate { $0.date >= dayStart && $0.date < dayEnd && !$0.isDeleted }
        )
        let sameDay = (try? context.fetch(descriptor)) ?? []
        return sameDay.contains { existing in
            existing.typeRawValue == candidate.typeRawValue
                && existing.startTime == candidate.startTime
                && existing.endTime == candidate.endTime
        }
    }

    // MARK: - WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in pushSummary() }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handle(message)
    }

    /// Message direct de la montre (iPhone joignable) : même traitement que
    /// didReceiveUserInfo, puis réponse une fois la commande appliquée.
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        handle(message, reply: replyHandler)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        handle(userInfo)
    }
}
