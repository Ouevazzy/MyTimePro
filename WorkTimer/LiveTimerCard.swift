//
//  LiveTimerCard.swift
//  WorkTimer
//
//  Carte d'accueil du chronomètre en direct : pointer arrivée / pause / départ.
//

import SwiftUI
import SwiftData

struct LiveTimerCard: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Le compteur suit la taille de texte choisie, comme le solde affiché juste en dessous.
    @ScaledMetric(relativeTo: .largeTitle) private var timerFontSize: CGFloat = DS.Font.statDisplay

    private let timer = TimerManager.shared

    // Édition de l'entrée générée au départ.
    @State private var editingWorkDay: WorkDay?
    @State private var showLongSessionSheet = false
    @State private var showAdjustStartSheet = false
    @State private var bounce = 0

    /// Cible du jour de la session et heures déjà saisies ce jour-là, relues
    /// hors du compteur (pas de requête à chaque seconde).
    @State private var goalTargetSeconds: TimeInterval = 0
    @State private var goalRecordedSeconds: TimeInterval = 0

    /// Une session en cours reste visible même si la carte est masquée :
    /// elle peut avoir été lancée par Siri ou depuis la montre.
    static func isVisible(settingEnabled: Bool, sessionActive: Bool) -> Bool {
        settingEnabled || sessionActive
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            header

            switch timer.state {
            case .idle:
                idleContent
            case .running, .paused:
                activeContent
            }
        }
        .padding()
        .dsContentSurface(cornerRadius: DS.Radius.card)
        .animation(reduceMotion ? nil : DS.Animation.cardToggle, value: timer.state)
        .sheet(item: $editingWorkDay) { day in
            NavigationStack {
                AddEditWorkDayView(workDay: day)
            }
        }
        .sheet(isPresented: $showLongSessionSheet) {
            if let start = timer.startDate {
                NavigationStack {
                    LongSessionSheet(
                        start: start,
                        onSave: { endDate in
                            let outcome = timer.stopAndSave(in: modelContext, at: endDate)
                            if outcome.result != .saved { Haptic.notification(.warning) }
                        },
                        onDiscard: {
                            timer.reset()
                            Haptic.notification(.warning)
                        }
                    )
                }
                // Deux lignes et un sélecteur : la mi-hauteur suffit.
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showAdjustStartSheet) {
            if let start = timer.startDate {
                NavigationStack {
                    AdjustStartSheet(start: start) { newStart in
                        if timer.adjustStart(to: newStart) {
                            Haptic.notification(.success)
                        } else {
                            Haptic.notification(.warning)
                        }
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        // Le jour de la session change avec l'arrivée ou sa correction.
        .task(id: timer.startDate) {
            loadGoalBase()
        }
        // Saisie, suppression ou import iCloud d'une entrée du jour.
        .onReceive(NotificationCenter.default.publisher(for: .workDaysDidChange)) { _ in
            loadGoalBase()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: DS.Spacing.sm) {
            HStack(spacing: DS.Spacing.sm) {
                Image(systemName: "timer")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(accentColor)
                    .frame(width: DS.Spacing.xl)
                    .accessibilityHidden(true)

                Text(statusTitle)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Spacer()

            // Heure d'arrivée touchable : corrige un chrono lancé en retard.
            if timer.isActive, let start = timer.startDate {
                Button {
                    Haptic.impact(.light)
                    showAdjustStartSheet = true
                } label: {
                    HStack(spacing: DS.Spacing.xs) {
                        Text("timer.startedAt".localized(start.formatted(.dateTime.hour().minute())))
                        Image(systemName: "pencil")
                            .accessibilityHidden(true)
                    }
                    .font(.caption)
                    .foregroundStyle(DS.Colors.secondaryText)
                    // Zone de toucher de 44 pt sans changer l'aspect de la légende.
                    .frame(minHeight: DS.Touch.minSize)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("timer.adjustStart.hint".localized)
                .accessibilityIdentifier("timer.adjustStart")
            }
        }
    }

    // MARK: - Idle

    private var idleContent: some View {
        VStack(spacing: DS.Spacing.sm) {
            Text("timer.idle.subtitle".localized)
                .font(.subheadline)
                .foregroundStyle(DS.Colors.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                Haptic.impact(.medium)
                bounce += 1
                timer.start()
                // Demande l'autorisation au moment où le rappel devient utile.
                if NotificationService.shared.timerReminderEnabled {
                    Task { _ = await NotificationService.shared.requestAuthorization() }
                }
            } label: {
                Label("timer.clockIn".localized, systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, DS.Spacing.xs)
                    .symbolEffect(.bounce, value: bounce)
            }
            .buttonStyle(.glassProminent)
            .tint(.green)
            .accessibilityIdentifier("timer.clockIn")
        }
    }

    // MARK: - Active (running / paused)

    private var activeContent: some View {
        VStack(spacing: DS.Spacing.md) {
            // Compteur qui tourne — mis à jour chaque seconde.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let now = context.date
                let workedSeconds = timer.workedSeconds(at: now)
                let breakSeconds = timer.breakSeconds(at: now)
                let showsBreak = breakSeconds >= 60 || timer.state == .paused
                let exceedsMaximum = timer.exceedsMaximumDuration(at: now)
                let goal = TimerManager.dailyGoal(
                    targetSeconds: goalTargetSeconds,
                    recordedSeconds: goalRecordedSeconds,
                    sessionWorkedSeconds: workedSeconds,
                    isPaused: timer.state == .paused,
                    now: now
                )
                VStack(spacing: DS.Spacing.xs) {
                    Text(Self.formatElapsed(workedSeconds))
                        .font(.system(size: timerFontSize, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(accentColor)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)

                    if let goal {
                        goalLabel(goal)
                    }

                    if showsBreak {
                        Label(
                            "timer.breakLabel".localized(Self.formatElapsed(breakSeconds)),
                            systemImage: "pause.circle"
                        )
                        .font(.caption)
                        .foregroundStyle(timer.state == .paused ? .orange : DS.Colors.secondaryText)
                        .contentTransition(.numericText())
                    }

                    if exceedsMaximum {
                        Label("timer.longSession.warning".localized, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                // VoiceOver : durée longue (« 1 heure, 5 minutes et 30 secondes »), pas une heure du jour.
                .accessibilityLabel(Text("timer.accessibility.elapsed".localized(
                    HoursFormatter.spokenText(seconds: max(0, workedSeconds), includeSeconds: true))))
                // Le libellé remplace le contenu regroupé : objectif, pause et alerte
                // sont lus ici, sinon VoiceOver ne les annonce jamais.
                .accessibilityValue(Text(spokenDetails(
                    goal: goal,
                    breakSeconds: showsBreak ? breakSeconds : nil,
                    exceedsMaximum: exceedsMaximum
                )))
            }

            HStack(spacing: DS.Spacing.sm) {
                // Pause / Reprendre
                Button {
                    Haptic.impact(.light)
                    if timer.state == .paused { timer.resume() } else { timer.pause() }
                } label: {
                    Label(
                        timer.state == .paused ? "timer.resume".localized : "timer.pause".localized,
                        systemImage: timer.state == .paused ? "play.fill" : "pause.fill"
                    )
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, DS.Spacing.xs)
                }
                .buttonStyle(.glass)
                .tint(.orange)

                // Départ
                Button {
                    stopTimer()
                } label: {
                    Label("timer.clockOut".localized, systemImage: "stop.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, DS.Spacing.xs)
                }
                .buttonStyle(.glassProminent)
                .tint(.red)
                .accessibilityIdentifier("timer.clockOut")
            }
        }
    }

    // MARK: - Actions

    private func stopTimer() {
        let outcome = timer.stopAndSave(in: modelContext)
        switch outcome.result {
        case .saved:
            editingWorkDay = outcome.workDay
        case .tooShort:
            Haptic.notification(.warning)
        case .tooLong:
            showLongSessionSheet = true
        case .notRunning, .failed:
            Haptic.notification(.error)
        }
    }

    /// Relit la cible du jour de la session et les heures déjà saisies ce jour-là.
    private func loadGoalBase(calendar: Calendar = .current) {
        guard let start = timer.startDate else {
            goalTargetSeconds = 0
            goalRecordedSeconds = 0
            return
        }
        let day = calendar.startOfDay(for: start)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { return }
        let descriptor = FetchDescriptor<WorkDay>(
            predicate: #Predicate<WorkDay> { entry in
                entry.date >= day && entry.date < nextDay && !entry.isDeleted
            }
        )
        let entries = (try? modelContext.fetch(descriptor)) ?? []
        let base = TimerManager.dailyGoalBase(
            expectedHours: UserSettings.shared.expectedDailyHours(for: day, calendar: calendar),
            entries: entries
        )
        goalTargetSeconds = base.targetSeconds
        goalRecordedSeconds = base.recordedSeconds
    }

    // MARK: - Objectif du jour

    @ViewBuilder
    private func goalLabel(_ goal: TimerManager.DailyGoal) -> some View {
        switch goal {
        case .reachedAt(let date):
            Label(
                "timer.goal.reachedAt".localized(date.formatted(.dateTime.hour().minute())),
                systemImage: "flag.checkered"
            )
            .font(.caption)
            .foregroundStyle(DS.Colors.secondaryText)
        case .reached(let overtimeSeconds):
            Label(
                "timer.goal.reached".localized(
                    WorkTimeCalculations.formattedSignedSecondsRounded(Int(overtimeSeconds.rounded()))),
                systemImage: "checkmark.circle.fill"
            )
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(DS.Colors.positive)
            .contentTransition(.numericText())
        }
    }

    /// Valeur VoiceOver : objectif, pause (durée longue) et alerte de plus de 24 h.
    private func spokenDetails(
        goal: TimerManager.DailyGoal?,
        breakSeconds: TimeInterval?,
        exceedsMaximum: Bool
    ) -> String {
        var parts: [String] = []
        switch goal {
        case .reachedAt(let date):
            parts.append("timer.goal.reachedAt".localized(date.formatted(.dateTime.hour().minute())))
        case .reached(let overtimeSeconds):
            parts.append("timer.goal.reached.accessibility".localized(
                HoursFormatter.spokenText(seconds: max(0, overtimeSeconds))))
        case nil:
            break
        }
        if timer.state == .paused {
            parts.append("timer.paused".localized)
        }
        if let breakSeconds {
            parts.append("timer.breakLabel".localized(HoursFormatter.spokenText(seconds: max(0, breakSeconds))))
        }
        if exceedsMaximum {
            parts.append("timer.longSession.warning".localized)
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Presentation helpers

    private var accentColor: Color {
        switch timer.state {
        case .idle: return .blue
        // Bleu « travail » et non vert : le vert est réservé au solde positif affiché juste en dessous.
        case .running: return DS.Colors.work
        case .paused: return .orange
        }
    }

    private var statusTitle: String {
        switch timer.state {
        case .idle: return "timer.title".localized
        case .running: return "timer.running".localized
        case .paused: return "timer.paused".localized
        }
    }

    /// Formate un intervalle en HH:MM:SS (ou H:MM:SS).
    static func formatElapsed(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%d:%02d:%02d", h, m, s)
    }
}

// MARK: - Session de plus de 24 h

/// Une session oubliée n'est jamais enregistrée telle quelle : l'utilisateur
/// indique sa véritable heure de fin ou abandonne la session.
private struct LongSessionSheet: View {
    let start: Date
    let onSave: (Date) -> Void
    let onDiscard: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var endDate: Date
    @State private var confirmDiscard = false

    init(start: Date, onSave: @escaping (Date) -> Void, onDiscard: @escaping () -> Void) {
        self.start = start
        self.onSave = onSave
        self.onDiscard = onDiscard
        let expectedHours = UserSettings.shared.expectedDailyHours(for: start)
        let defaultHours = expectedHours > 0 ? expectedHours : 8
        _endDate = State(initialValue: start.addingTimeInterval(defaultHours * 3600))
    }

    var body: some View {
        Form {
            Section {
                Text("timer.longSession.message".localized)
                    .font(.subheadline)
                    .foregroundStyle(DS.Colors.secondaryText)

                DatePicker(
                    "timer.longSession.endTime".localized,
                    selection: $endDate,
                    in: start.addingTimeInterval(60)...start.addingTimeInterval(TimerManager.maximumSessionSeconds),
                    displayedComponents: [.date, .hourAndMinute]
                )
            }

            Section {
                Button("timer.longSession.discard".localized, role: .destructive) {
                    confirmDiscard = true
                }
            }
        }
        .navigationTitle("timer.longSession.title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("action.cancel".localized) { dismiss() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("action.save".localized) {
                    onSave(endDate)
                    dismiss()
                }
                .fontWeight(.semibold)
            }
        }
        .confirmationDialog(
            "timer.longSession.discardConfirm".localized,
            isPresented: $confirmDiscard,
            titleVisibility: .visible
        ) {
            Button("timer.longSession.discard".localized, role: .destructive) {
                onDiscard()
                dismiss()
            }
            Button("action.cancel".localized, role: .cancel) {}
        }
    }
}

// MARK: - Correction de l'heure d'arrivée

/// Corrige l'heure d'arrivée d'une session lancée en retard. Les bornes
/// viennent de `TimerManager.startAdjustmentRange` (pas dans le futur, pas avant
/// minuit de la veille, pas après une pause déjà commencée).
private struct AdjustStartSheet: View {
    let onSave: (Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var startDate: Date
    /// Plage figée à l'ouverture : le sélecteur ne doit pas bouger pendant la saisie.
    private let range: ClosedRange<Date>
    private let openedAt: Date
    /// Plage qui déborde sur la veille (presque toujours) : le jour est aussi proposé,
    /// sinon une arrivée avant minuit serait inaccessible pour un chrono lancé juste après.
    private let showsDate: Bool

    /// Raccourcis proposés : « il y a 5, 10 ou 15 min ».
    private static let shortcutMinutes = [5, 10, 15]

    init(start: Date, onSave: @escaping (Date) -> Void) {
        self.onSave = onSave
        let now = Date()
        let allowed = TimerManager.shared.startAdjustmentRange(now: now) ?? start...start
        openedAt = now
        range = allowed
        showsDate = !Calendar.current.isDate(allowed.lowerBound, inSameDayAs: allowed.upperBound)
        _startDate = State(initialValue: min(max(start, allowed.lowerBound), allowed.upperBound))
    }

    var body: some View {
        Form {
            Section {
                DatePicker(
                    "timer.adjustStart.time".localized,
                    selection: $startDate,
                    in: range,
                    displayedComponents: showsDate ? [.date, .hourAndMinute] : [.hourAndMinute]
                )
            } footer: {
                Text("timer.adjustStart.footer".localized)
            }

            Section {
                ForEach(Self.shortcutMinutes, id: \.self) { minutes in
                    let date = openedAt.addingTimeInterval(-Double(minutes) * 60)
                    Button("timer.adjustStart.minutesAgo".localized(minutes)) {
                        Haptic.impact(.light)
                        startDate = date
                    }
                    // Hors plage (p. ex. après le début d'une pause) : raccourci indisponible.
                    .disabled(!range.contains(date))
                }
            }
        }
        .navigationTitle("timer.adjustStart.title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("action.cancel".localized) { dismiss() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("action.save".localized) {
                    onSave(startDate)
                    dismiss()
                }
                .fontWeight(.semibold)
            }
        }
    }
}

// Permet la présentation via `.sheet(item:)`.
extension WorkDay: Identifiable {}

#Preview {
    ScrollView {
        LiveTimerCard()
            .padding()
    }
    .modelContainer(for: WorkDay.self, inMemory: true)
}
