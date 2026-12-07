import SwiftUI

struct DisplaySettingsSection: View {
    @Bindable var settings: UserSettings
    @Binding var activeSection: SettingsSection?

    var body: some View {
        SettingsCard(
            title: "settings.display.title".localized, icon: "display", color: .purple,
            isExpanded: activeSection == .display,
            onToggle: {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
                    activeSection = activeSection == .display ? nil : .display
                }
            }
        ) {
            VStack(spacing: DS.Spacing.lg) {
                Toggle("settings.display.decimalFormat".localized, isOn: $settings.useDecimalHours).tint(.blue)
                FormatPreviewView(useDecimalHours: settings.useDecimalHours)
                    // Le widget lit ce réglage dans l'App Group : on le met à jour tout de suite.
                    .onChange(of: settings.useDecimalHours) { _, newValue in
                        WidgetSnapshotService.writeHourFormat(useDecimalHours: newValue)
                    }

                Divider()

                VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                    Toggle("settings.display.showTimer".localized, isOn: $settings.showLiveTimer)
                        .tint(.blue)
                        .accessibilityIdentifier("settings.display.showTimer")
                    Text("settings.display.showTimer.help".localized)
                        .font(.caption).foregroundStyle(.secondary)
                }

                if UIApplication.shared.supportsAlternateIcons {
                    Divider()
                    AppIconSettingsRow()
                }
            }
            .padding(.vertical, 5).padding(.horizontal)
        }
    }
}

// MARK: - FormatPreviewView

struct FormatPreviewView: View {
    let useDecimalHours: Bool
    private let examples: [Double] = [7.5, 8.0, 9.75]

    var body: some View {
        VStack(spacing: 12) {
            ForEach(examples, id: \.self) { hours in
                HStack {
                    Text("settings.display.example".localized).foregroundStyle(.secondary)
                    Spacer()
                    // Même formateur que l'affichage réel : l'aperçu lui correspond exactement.
                    Text(HoursFormatter(useDecimalHours: useDecimalHours).string(hours: hours)).fontWeight(.medium)
                }
                .padding(.vertical, 5)
            }
        }
    }
}

// MARK: - ImprovedWeeklyHoursPickerView

struct ImprovedWeeklyHoursPickerView: View {
    @Binding var hours: Double
    @Binding var isPresented: Bool
    let onSave: (Double) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Grand chiffre : suit la taille du texte choisie (Dynamic Type).
    @ScaledMetric(relativeTo: .largeTitle) private var valueFontSize: CGFloat = 60
    @State private var animateSlider = false
    @State private var selectedPreset: Double?

    /// Préréglages ; libellés construits dans le format de la région (« 37.5 h » / « 37,5 h »).
    let presets: [(label: String, value: Double)] = [35.0, 37.5, 39.0, 40.0, 42.0].map {
        (HoursFormatter.decimalText(hours: $0, fractionLength: 0...1), $0)
    }

    var body: some View {
        VStack(spacing: 20) {
            Text("settings.display.weeklyHours".localized).font(.largeTitle).fontWeight(.bold)
            Text(HoursFormatter.decimalText(hours: hours, fractionDigits: 1))
                .font(.system(size: valueFontSize, weight: .bold, design: .rounded)).foregroundStyle(.blue)
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.top, 20)
            sliderSection
            presetsSection
            adjustSection
            Spacer()
        }
        .padding()
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("action.cancel".localized) { isPresented = false }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("action.save".localized) { onSave(hours); isPresented = false }
                    .fontWeight(.semibold)
            }
        }
    }

    private var sliderSection: some View {
        VStack(spacing: 8) {
            HStack {
                Text(HoursFormatter.decimalText(hours: 1, fractionDigits: 0)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(HoursFormatter.decimalText(hours: 80, fractionDigits: 0)).font(.caption).foregroundStyle(.secondary)
            }
            Slider(value: $hours, in: 1...80, step: 0.5)
                .tint(.blue)
                .accessibilityLabel("settings.display.weeklyHours".localized)
                .accessibilityValue("settings.display.hoursValue".localized((hours).decimalText(1)))
                .scaleEffect(x: animateSlider || reduceMotion ? 1.0 : 0.9, y: 1.0)
                .onAppear {
                    // Réduire les animations : le curseur apparaît directement à sa taille.
                    guard !reduceMotion else { animateSlider = true; return }
                    withAnimation(.spring(response: 0.5, dampingFraction: 0.7).delay(0.3)) {
                        animateSlider = true
                    }
                }
        }
        .padding(.vertical, 20)
    }

    private var presetsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("settings.display.presets.common".localized).font(.headline)
            HStack {
                ForEach(presets, id: \.value) { preset in
                    Button(action: {
                        withAnimation(reduceMotion ? nil : .default) { hours = preset.value; selectedPreset = preset.value }
                    }) {
                        Text(preset.label).padding(.vertical, 8).padding(.horizontal, 12)
                            .background(RoundedRectangle(cornerRadius: 20)
                                .fill(selectedPreset == preset.value ? Color.blue : Color(.systemGray5)))
                            .foregroundStyle(selectedPreset == preset.value ? .white : .primary)
                    }
                    // Le préréglage actif est annoncé par VoiceOver, pas seulement par la couleur.
                    .accessibilityAddTraits(selectedPreset == preset.value ? .isSelected : [])
                }
            }
            .padding(.vertical, 10)
        }
    }

    private var adjustSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("settings.display.adjustment.precise".localized).font(.headline)
            HStack {
                Button(action: { if hours > 0 { hours -= 0.5 } }) {
                    Image(systemName: "minus.circle.fill").font(.title).foregroundStyle(.red)
                }
                .accessibilityLabel("settings.display.adjustment.remove30".localized)
                Spacer()
                Button(action: { hours = 40.0 }) {
                    Text("settings.display.standardHours".localized).padding(.vertical, 8).padding(.horizontal, 15)
                        .background(RoundedRectangle(cornerRadius: 20).stroke(Color.blue, lineWidth: 1))
                        .foregroundStyle(.blue)
                }
                Spacer()
                Button(action: { if hours < 80 { hours += 0.5 } }) {
                    Image(systemName: "plus.circle.fill").font(.title).foregroundStyle(.green)
                }
                .accessibilityLabel("settings.display.adjustment.add30".localized)
            }
        }
    }
}

#Preview {
    DisplaySettingsSection(settings: UserSettings.shared, activeSection: .constant(.display))
        .padding()
}
