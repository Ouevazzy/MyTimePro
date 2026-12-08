//
//  NotificationSettingsViews.swift
//  WorkTimer
//
//  Écran des rappels : lié directement aux réglages de NotificationService.
//

import SwiftUI

// MARK: - SwiftUI View for Notification Settings
struct NotificationSettingsView: View {
    @Environment(\.openURL) private var openURL
    /// Réglages lus et modifiés directement : aucune copie locale à resynchroniser.
    @Bindable private var notificationService = NotificationService.shared
    @State private var showingAuthorizationAlert = false
    @State private var showTestSentAlert = false

    private var activeReminderDaysCount: Int {
        notificationService.reminderDays.filter { $0 }.count
    }

    var body: some View {
        List {
            // Section autorisation
            Section {
                HStack {
                    Image(systemName: notificationService.isAuthorized ? "bell.badge.fill" : "bell.slash.fill")
                        .foregroundStyle(notificationService.isAuthorized ? .green : .red)
                        .font(.title2)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("notification.title".localized)
                            .font(.headline)
                        Text(notificationService.isAuthorized ? "notification.authorized".localized : "notification.unauthorized".localized)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if !notificationService.isAuthorized {
                        Button("notification.authorize".localized) {
                            Task {
                                let granted = await notificationService.requestAuthorization()
                                if !granted {
                                    showingAuthorizationAlert = true
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("notification.section.authorization".localized)
            }

            // Section jours de rappel
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text("notification.section.activeDays".localized)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    ReminderDaysPicker(
                        selection: $notificationService.reminderDays,
                        isEnabled: notificationService.isAuthorized
                    )
                    // Au-delà, les ronds deviendraient plus larges que l'écran.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                }
                .padding(.vertical, 4)
            } header: {
                Text("notification.section.notificationDays".localized)
            } footer: {
                Text("notification.section.selectDaysHelp".localized)
            }

            // Section rappel matin
            Section {
                Toggle(isOn: $notificationService.morningReminderEnabled) {
                    Label("notification.reminder.morning".localized, systemImage: "sunrise.fill")
                }
                .disabled(!notificationService.isAuthorized)

                if notificationService.morningReminderEnabled {
                    DatePicker(
                        "notification.reminder.time".localized,
                        selection: $notificationService.morningReminderTime,
                        displayedComponents: .hourAndMinute
                    )
                    .disabled(!notificationService.isAuthorized)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            } header: {
                Text("notification.reminder.arrival".localized)
            } footer: {
                if notificationService.morningReminderEnabled {
                    Text(scheduleSummary)
                }
            }
            .animation(DS.Animation.micro, value: notificationService.morningReminderEnabled)

            // Section rappel soir
            Section {
                Toggle(isOn: $notificationService.eveningReminderEnabled) {
                    Label("notification.reminder.evening".localized, systemImage: "sunset.fill")
                }
                .disabled(!notificationService.isAuthorized)

                if notificationService.eveningReminderEnabled {
                    DatePicker(
                        "notification.reminder.time".localized,
                        selection: $notificationService.eveningReminderTime,
                        displayedComponents: .hourAndMinute
                    )
                    .disabled(!notificationService.isAuthorized)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            } header: {
                Text("notification.reminder.departure".localized)
            } footer: {
                if notificationService.eveningReminderEnabled {
                    Text(scheduleSummary)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: notificationService.eveningReminderEnabled)

            // Section chrono oublié
            Section {
                Toggle(isOn: $notificationService.timerReminderEnabled) {
                    Label("notification.reminder.timer".localized, systemImage: "timer")
                }
                .disabled(!notificationService.isAuthorized)
            } footer: {
                Text("notification.reminder.timer.help".localized)
            }

            // Section test
            Section {
                Button {
                    notificationService.sendTestNotification()
                    Haptic.notification(.success)
                    showTestSentAlert = true
                } label: {
                    HStack {
                        Label("notification.test.send".localized, systemImage: "paperplane.fill")
                        Spacer()
                        Image(systemName: "arrow.right.circle")
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!notificationService.isAuthorized)
            } footer: {
                Text("notification.test.footer".localized)
            }
        }
        .navigationTitle("notification.title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .alert("notification.alert.disabled.title".localized, isPresented: $showingAuthorizationAlert) {
            Button("notification.alert.openSettings".localized) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
            Button("action.cancel".localized, role: .cancel) { }
        } message: {
            Text("notification.alert.disabled.message".localized)
        }
        .alert("notification.alert.sent.title".localized, isPresented: $showTestSentAlert) {
            Button("action.done".localized, role: .cancel) { }
        } message: {
            Text("notification.alert.sent.message".localized)
        }
        .onAppear {
            notificationService.checkAuthorizationStatus()
        }
    }

    private var scheduleSummary: String {
        "notification.reminder.scheduleSummary".localized(
            activeReminderDaysCount,
            activeReminderDaysCount == 1 ? "time.day".localized : "time.days".localized
        )
    }
}

// MARK: - Reminder Days Picker
/// Les sept jours de rappel. Les ronds suivent la taille du texte ; quand ils
/// ne tiennent plus sur une ligne, ils passent sur plusieurs lignes.
struct ReminderDaysPicker: View {
    @Binding var selection: [Bool]
    let isEnabled: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var scaledSize: CGFloat = 40
    private let spacing: CGFloat = 8

    /// 40 pt jusqu'aux tailles d'accessibilité, puis le rond grandit avec le texte,
    /// sans jamais rétrécir. Plafond de 66 pt : quatre ronds par ligne tiennent
    /// même sur un iPhone de 375 pt (environ 303 pt de place dans la liste).
    private var diameter: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? min(max(scaledSize, 40), 66) : 40
    }

    var body: some View {
        // Une ligne de 7 si elle tient, sinon des lignes équilibrées (4 + 3, puis 3 + 3 + 1)
        // plutôt qu'un jour seul sur la dernière ligne.
        ViewThatFits(in: .horizontal) {
            row(size: diameter, spacing: spacing)
            if !dynamicTypeSize.isAccessibilitySize {
                // Les 7 ronds de 40 pt demandent 328 pt : un iPhone de 390 ou 393 pt
                // n'en offre qu'environ 320 dans la liste. Des ronds un peu plus
                // serrés gardent les jours sur une ligne, comme sur un grand écran.
                row(size: 38, spacing: 4)
            }
            grid(columns: 4)
            grid(columns: 3)
        }
    }

    private func row(size: CGFloat, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) { days(size: size) }
    }

    private func grid(columns: Int) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.fixed(diameter), spacing: spacing), count: columns),
            alignment: .leading,
            spacing: spacing
        ) { days(size: diameter) }
    }

    private func days(size: CGFloat) -> some View {
        ForEach(0..<7, id: \.self) { index in
            DayToggleButton(
                day: NotificationService.shortDayNames[index],
                accessibilityName: NotificationService.dayNames[index],
                isSelected: selection.indices.contains(index) && selection[index],
                isEnabled: isEnabled,
                size: size
            ) {
                guard selection.indices.contains(index) else { return }
                selection[index].toggle()
            }
        }
    }
}

// MARK: - Day Toggle Button
struct DayToggleButton: View {
    let day: String
    let accessibilityName: String
    let isSelected: Bool
    let isEnabled: Bool
    var size: CGFloat = 40
    let action: () -> Void

    var body: some View {
        Button(action: {
            action()
        }) {
            Text(day)
                .font(.caption)
                .fontWeight(isSelected ? .bold : .regular)
                .foregroundStyle(textColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 2)
                .frame(width: size, height: size)
                .background(Circle().fill(fillColor))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(isSelected ? "notification.day.selected".localized : "notification.day.notSelected".localized)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // Sans autorisation, les jours restent lisibles : l'ancien estompage à 50 %
    // donnait du blanc sur bleu pâle. Un jour choisi garde son texte bleu sur
    // un fond bleu léger, un jour non choisi passe en gris.
    private var textColor: Color {
        switch (isSelected, isEnabled) {
        case (true, true): .white
        case (true, false): .blue
        case (false, true): .primary
        case (false, false): .secondary
        }
    }

    private var fillColor: Color {
        switch (isSelected, isEnabled) {
        case (true, true): .blue
        case (true, false): .blue.opacity(0.15)
        case (false, _): Color(.systemGray5)
        }
    }
}

#Preview {
    NavigationStack {
        NotificationSettingsView()
    }
}
