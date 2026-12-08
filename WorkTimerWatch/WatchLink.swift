//
//  WatchLink.swift
//  WorkTimerWatch
//
//  Pont WatchConnectivity côté montre : reçoit le résumé de l'iPhone et lui
//  envoie les commandes (chrono, création de journée).
//

import Foundation
import Observation
import WatchConnectivity

/// Clés de protocole partagées avec l'iPhone (doivent rester identiques des deux côtés).
enum WatchKeys {
    static let command = "cmd"
    static let date = "date"
    static let start = "start"
    static let end = "end"
    static let breakSeconds = "break"
    static let type = "type"
    static let bonus = "bonus"
    /// Commandes du chrono envoyées avant celle-ci par transferUserInfo et pas encore
    /// confirmées : l'iPhone les traite d'abord, dans l'ordre (doublons écartés).
    static let precedingCommands = "preceding"

    static let overtimeSeconds = "overtimeSeconds"
    // Clés du résumé de la semaine : définies dans WatchWeeklySummary, partagé avec l'iPhone.
    static let weeklyHours = WatchWeeklySummary.Keys.weeklyHours
    /// Moment du calcul du résumé : « cette semaine » ne vaut que pour sa semaine.
    static let summaryDate = WatchWeeklySummary.Keys.summaryDate
    static let vacationBalance = "vacationBalance"
    static let timerActive = "timerActive"
    static let timerStart = "timerStart"
    static let timerPaused = "timerPaused"
    static let timerPausedAccumulated = "timerPausedAccumulated"
    static let timerPauseStartedAt = "timerPauseStartedAt"
    static let useDecimalHours = "useDecimalHours"
    static let currencyCode = "currencyCode"
    static let hourlyRate = "hourlyRate"
    /// Dernières heures saisies sur l'iPhone, en minutes depuis minuit (sans date).
    static let lastStartMinutes = "lastStartMinutes"
    static let lastEndMinutes = "lastEndMinutes"
    /// Dernière durée de pause, en secondes.
    static let lastBreakSeconds = "lastBreakSeconds"
}

@Observable
final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()

    // Résumé reçu de l'iPhone
    var overtimeSeconds: Int = 0
    var weeklyHours: Double = 0
    /// Moment du calcul de `weeklyHours` sur l'iPhone (à défaut, celui de l'envoi).
    var summaryDate: Date?
    var vacationBalance: Double = 0
    var useDecimalHours: Bool = false
    var currencyCode: String = "EUR"
    var hourlyRate: Double = 0
    /// Dernières heures saisies sur l'iPhone (valeurs proposées à l'ajout d'une journée).
    /// `nil` tant que l'iPhone ne les a pas envoyées : la saisie garde 8h-17h et 1 h.
    var lastStartMinutes: Int?
    var lastEndMinutes: Int?
    var lastBreakSeconds: TimeInterval?

    // État du chrono (miroir de l'iPhone, avec retour local immédiat)
    var timerActive: Bool = false
    var timerStart: Date?
    var timerPaused: Bool = false
    var pausedAccumulated: TimeInterval = 0
    var pauseStartedAt: Date?

    var isReachable: Bool = false

    var lastSubmission = UserDefaults.standard.string(forKey: "watch.lastSubmission")
    var submissionStatus = UserDefaults.standard.string(forKey: "watch.submissionStatus") ?? ""
    private var pendingTimerID = UserDefaults.standard.string(forKey: "watch.pendingTimerID")

    /// Envois vers l'iPhone, dans l'ordre (persistés) : la tête est l'envoi en cours.
    @ObservationIgnored private var outbox: [[String: Any]] =
        UserDefaults.standard.array(forKey: "watch.outbox") as? [[String: Any]] ?? []
    @ObservationIgnored private var isSendingMessage = false
    /// Commandes du chrono parties par transferUserInfo, dans l'ordre, que l'iPhone
    /// n'a pas encore confirmées (persistées). Un transfert livré à l'iPhone n'est pas
    /// forcément traité : l'app iPhone peut être fermée. Elles sont jointes au
    /// prochain message direct pour que l'iPhone ne les applique jamais après lui.
    @ObservationIgnored private var awaitingTimerCommands: [[String: Any]] =
        UserDefaults.standard.array(forKey: "watch.awaitingTimerCommands") as? [[String: Any]] ?? []
    private static let awaitingTimerCommandsLimit = 20

    private override init() { super.init() }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if pendingTimerID != nil, let state = UserDefaults.standard.dictionary(forKey: "watch.pendingTimerState") {
            let start = state["start"] as? Double ?? 0
            let pause = state["pause"] as? Double ?? 0
            timerActive = start > 0
            timerStart = timerActive ? Date(timeIntervalSince1970: start) : nil
            timerPaused = pause > 0
            pauseStartedAt = timerPaused ? Date(timeIntervalSince1970: pause) : nil
            pausedAccumulated = state["accumulated"] as? Double ?? 0
        }
        session.delegate = self
        session.activate()
    }

    /// Heures de la semaine en cours : le résumé reçu un vendredi ne vaut plus le lundi,
    /// même réappliqué au lancement, tant que l'iPhone n'a pas envoyé la nouvelle semaine.
    func currentWeeklyHours(at now: Date = Date()) -> Double {
        Calendar.workWeek.currentWeekHours(weeklyHours, computedAt: summaryDate, now: now)
    }

    // MARK: - Calcul du temps écoulé (identique à l'iPhone)
    func workedSeconds(at now: Date = Date()) -> TimeInterval {
        guard let start = timerStart else { return 0 }
        let gross = max(0, now.timeIntervalSince(start))
        return max(0, gross - breakSeconds(at: now))
    }

    func breakSeconds(at now: Date = Date()) -> TimeInterval {
        var total = pausedAccumulated
        if let pauseStart = pauseStartedAt { total += max(0, now.timeIntervalSince(pauseStart)) }
        return total
    }

    // MARK: - Commandes → iPhone (avec retour local optimiste)

    func startTimer() {
        let now = Date()
        timerActive = true
        timerStart = now
        timerPaused = false
        pausedAccumulated = 0
        pauseStartedAt = nil
        sendTimer("start", at: now, sessionStart: now)
    }

    func pauseTimer() {
        guard timerActive, !timerPaused else { return }
        timerPaused = true
        let now = Date()
        pauseStartedAt = now
        sendTimer("pause", at: now, sessionStart: timerStart)
    }

    func resumeTimer() {
        guard let pauseStart = pauseStartedAt else { return }
        let now = Date()
        pausedAccumulated += max(0, now.timeIntervalSince(pauseStart))
        pauseStartedAt = nil
        timerPaused = false
        sendTimer("resume", at: now, sessionStart: timerStart)
    }

    func stopTimer() {
        let now = Date()
        let start = timerStart
        timerActive = false
        timerStart = nil
        timerPaused = false
        pausedAccumulated = 0
        pauseStartedAt = nil
        sendTimer("stop", at: now, sessionStart: start)
    }

    func createDay(date: Date, type: String, start: Date, end: Date, breakSeconds: TimeInterval, bonus: Double) {
        let id = UUID().uuidString
        lastSubmission = id
        UserDefaults.standard.set(id, forKey: "watch.lastSubmission")
        setSubmissionStatus("pending")
        deliver([
            "submissionID": id,
            WatchKeys.command: "createDay",
            WatchKeys.date: date.timeIntervalSince1970,
            WatchKeys.type: type,
            WatchKeys.start: start.timeIntervalSince1970,
            WatchKeys.end: end.timeIntervalSince1970,
            WatchKeys.breakSeconds: breakSeconds,
            WatchKeys.bonus: bonus
        ])
    }

    private func sendTimer(_ command: String, at date: Date, sessionStart: Date?) {
        guard let sessionStart else { return }
        let id = UUID().uuidString
        pendingTimerID = id
        UserDefaults.standard.set(id, forKey: "watch.pendingTimerID")
        deliver([
            WatchKeys.command: command, "timerCommandID": id,
            WatchKeys.start: sessionStart.timeIntervalSince1970,
            WatchKeys.end: date.timeIntervalSince1970
        ])
        let state: [String: Any] = [
            "start": timerStart?.timeIntervalSince1970 ?? 0,
            "pause": pauseStartedAt?.timeIntervalSince1970 ?? 0,
            "accumulated": pausedAccumulated
        ]
        UserDefaults.standard.set(state, forKey: "watch.pendingTimerState")
    }

    private func setSubmissionStatus(_ status: String) {
        submissionStatus = status
        UserDefaults.standard.set(status, forKey: "watch.submissionStatus")
    }

    // MARK: - Transport vers l'iPhone

    /// Envoie une commande ou une journée en gardant l'ordre. iPhone joignable :
    /// message direct, qui réveille l'app iPhone en arrière-plan. Sinon, ou en cas
    /// d'erreur : transferUserInfo, qui attend le prochain lancement de l'app.
    /// Les deux voies ne gardent pas l'ordre entre elles : un message direct emporte
    /// les commandes du chrono encore en attente sur transferUserInfo, et l'iPhone
    /// ignore un identifiant déjà traité si les deux voies livrent le même envoi.
    private func deliver(_ payload: [String: Any]) {
        outbox.append(payload)
        saveOutbox()
        flushOutbox()
    }

    private func flushOutbox() {
        let session = WCSession.default
        // Un seul message direct à la fois ; la file reprend à l'activation.
        while !isSendingMessage, let payload = outbox.first, session.activationState == .activated {
            guard session.isReachable else {
                transferInOrder(payload)
                popOutbox()
                continue
            }
            var message = payload
            if Self.isTimerCommand(payload), !awaitingTimerCommands.isEmpty {
                message[WatchKeys.precedingCommands] = awaitingTimerCommands
            }
            isSendingMessage = true
            session.sendMessage(message, replyHandler: { reply in
                Task { @MainActor in self.messageDidFinish(payload, reply: reply) }
            }, errorHandler: { _ in
                Task { @MainActor in self.messageDidFail(payload) }
            })
        }
    }

    private func messageDidFinish(_ payload: [String: Any], reply: [String: Any]) {
        popOutbox()
        isSendingMessage = false
        // Commande du chrono traitée : celles qu'elle emportait l'ont été avant elle.
        if Self.isTimerCommand(payload), reply["ok"] as? Bool == true {
            setAwaitingTimerCommands([])
        }
        applySubmissionResult(reply)
        flushOutbox()
    }

    /// iPhone devenu injoignable ou délai dépassé : repli sur transferUserInfo,
    /// avec le même identifiant pour que l'iPhone écarte un éventuel doublon.
    private func messageDidFail(_ payload: [String: Any]) {
        transferInOrder(payload)
        popOutbox()
        isSendingMessage = false
        flushOutbox()
    }

    /// transferUserInfo garde l'ordre entre ses propres envois ; une commande du
    /// chrono reste en attente de confirmation pour être jointe au prochain message direct.
    private func transferInOrder(_ payload: [String: Any]) {
        WCSession.default.transferUserInfo(payload)
        guard Self.isTimerCommand(payload) else { return }
        var awaiting = awaitingTimerCommands + [payload]
        if awaiting.count > Self.awaitingTimerCommandsLimit {
            awaiting.removeFirst(awaiting.count - Self.awaitingTimerCommandsLimit)
        }
        setAwaitingTimerCommands(awaiting)
    }

    /// L'iPhone a traité la commande `id` : elle et celles d'avant ne sont plus en attente.
    private func confirmTimerCommand(_ id: String) {
        guard let index = awaitingTimerCommands.firstIndex(where: { $0["timerCommandID"] as? String == id }) else { return }
        setAwaitingTimerCommands(Array(awaitingTimerCommands.dropFirst(index + 1)))
    }

    private func setAwaitingTimerCommands(_ commands: [[String: Any]]) {
        awaitingTimerCommands = commands
        UserDefaults.standard.set(commands, forKey: "watch.awaitingTimerCommands")
    }

    private static func isTimerCommand(_ payload: [String: Any]) -> Bool {
        payload["timerCommandID"] is String
    }

    private func popOutbox() {
        guard !outbox.isEmpty else { return }
        outbox.removeFirst()
        saveOutbox()
    }

    private func saveOutbox() {
        UserDefaults.standard.set(outbox, forKey: "watch.outbox")
    }

    /// Résultat d'une journée envoyée, reçu en réponse directe ou par transferUserInfo.
    private func applySubmissionResult(_ info: [String: Any]) {
        guard let id = info["submissionID"] as? String, let saved = info["saved"] as? Bool else { return }
        if lastSubmission == id { setSubmissionStatus(saved ? "saved" : "failed") }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor in applySubmissionResult(userInfo) }
    }

    // MARK: - Réception du résumé

    private func apply(_ context: [String: Any]) {
        Task { @MainActor in
            if let v = context[WatchKeys.overtimeSeconds] as? Int { overtimeSeconds = v }
            // Heures et date du calcul vont ensemble (règle testée dans WatchWeeklySummary).
            if let summary = WatchWeeklySummary(context: context) {
                weeklyHours = summary.hours
                summaryDate = summary.computedAt
            }
            if let v = context[WatchKeys.vacationBalance] as? Double { vacationBalance = v }
            if let v = context[WatchKeys.useDecimalHours] as? Bool { useDecimalHours = v }
            if let v = context[WatchKeys.currencyCode] as? String { currencyCode = v }
            if let v = context[WatchKeys.hourlyRate] as? Double { hourlyRate = v }
            if let v = context[WatchKeys.lastStartMinutes] as? Int { lastStartMinutes = v }
            if let v = context[WatchKeys.lastEndMinutes] as? Int { lastEndMinutes = v }
            if let v = context[WatchKeys.lastBreakSeconds] as? Double { lastBreakSeconds = v }

            if let lastID = context["lastTimerCommandID"] as? String {
                confirmTimerCommand(lastID)
            }
            if let pendingTimerID {
                guard context["lastTimerCommandID"] as? String == pendingTimerID else { return }
                self.pendingTimerID = nil
                UserDefaults.standard.removeObject(forKey: "watch.pendingTimerID")
            }
            if let active = context[WatchKeys.timerActive] as? Bool {
                timerActive = active
                let startTI = context[WatchKeys.timerStart] as? Double ?? 0
                timerStart = (active && startTI > 0) ? Date(timeIntervalSince1970: startTI) : nil
                timerPaused = context[WatchKeys.timerPaused] as? Bool ?? false
                pausedAccumulated = context[WatchKeys.timerPausedAccumulated] as? Double ?? 0
                let pauseTI = context[WatchKeys.timerPauseStartedAt] as? Double ?? 0
                pauseStartedAt = pauseTI > 0 ? Date(timeIntervalSince1970: pauseTI) : nil
            }
        }
    }

    // MARK: - WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            isReachable = session.isReachable
            // Envois restés en file (session pas encore active, app fermée pendant un envoi).
            flushOutbox()
        }
        apply(session.receivedApplicationContext)
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in isReachable = session.isReachable }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        apply(applicationContext)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        apply(message)
    }
}
