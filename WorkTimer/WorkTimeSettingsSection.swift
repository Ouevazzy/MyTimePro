import SwiftUI
import SwiftData

struct WorkTimeSettingsSection: View {
    @Bindable var settings: UserSettings
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<WorkDay> {
        !$0.isDeleted &&
        ($0.typeRawValue == "workDayType.vacation" || $0.typeRawValue == "workDayType.halfDayVacation")
    }, sort: \WorkDay.date, order: .reverse) private var vacationWorkDays: [WorkDay]
    @Binding var activeSection: SettingsSection?
    @Binding var showConfetti: Bool

    @State private var effectiveDate = Date()
    @State private var showingHoursPicker = false
    @State private var weeklyHours: Double = UserSettings.shared.weeklyHours
    @State private var showVacationDetails = false
    @State private var initialBalanceUnit: BalanceUnit = .days
    @State private var editingDay: DayHourSelection?
    @State private var showRecalcConfirm = false
    @State private var isRecalculating = false
    @State private var recalcUpdatedCount: Int?
    @State private var scheduleBaseline: String = ""
    @State private var overtimeRefreshTask: Task<Void, Never>?

    enum BalanceUnit: String, CaseIterable, Identifiable {
        case days, hours
        var id: String { rawValue }
        var label: String { self == .days ? "settings.vacation.unit.days".localized : "settings.vacation.unit.hours".localized }
    }

    private let weekDays = ["day.monday".localized, "day.tuesday".localized, "day.wednesday".localized, "day.thursday".localized, "day.friday".localized, "day.saturday".localized, "day.sunday".localized]

    /// Horaire quotidien affiché. Valeur exacte : l'arrondi se fait à l'affichage,
    /// jamais dans le réglage enregistré (40 h sur 6 jours = 6,666… h, pas 6,67 h).
    private var calculatedDailyHours: Double {
        let count = settings.workingDays.filter { $0 }.count
        guard count > 0 else { return 0 }
        return settings.weeklyHours / Double(count)
    }

    private var yearlyVacationStats: (used: Double, remaining: Double, carryIn: Double, annual: Double) {
        let year = Calendar.current.component(.year, from: Date())
        let entitlement = Double(settings.annualVacationDays)
        let stats = VacationCalculations.remainingStats(for: year, workDays: vacationWorkDays, annualEntitlement: entitlement)
        return (stats.used, stats.remaining, stats.carryIn, entitlement)
    }

    var body: some View {
        SettingsCard(
            title: "settings.workTime.title".localized, icon: "clock.fill", color: .blue,
            isExpanded: activeSection == .workTime,
            onToggle: {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
                    activeSection = activeSection == .workTime ? nil : .workTime
                }
            }
        ) {
            VStack(spacing: 20) {
                DatePicker("settings.contract.effective".localized, selection: $effectiveDate,
                           in: settings.latestContractStart..., displayedComponents: .date)
                scheduleModeRow
                if settings.useCustomDailyHours {
                    perDayHoursRow
                } else {
                    weeklyHoursRow
                    workingDaysRow
                    dailyHoursRow
                }
                recalculateRow
                hourlyRateRow
                vacationDaysRow
                advancedVacationRow
            }
            .padding()
        }
        .sheet(isPresented: $showingHoursPicker) {
            NavigationStack {
                ImprovedWeeklyHoursPickerView(
                    hours: $weeklyHours, isPresented: $showingHoursPicker,
                    onSave: { newValue in
                        // Le didSet de weeklyHours recalcule standardDailyHours à la valeur exacte.
                        settings.editContract(effective: effectiveDate, hasEntriesBefore: hasEntriesBefore) {
                            settings.weeklyHours = newValue
                        }
                    }
                )
            }
        }
        .sheet(isPresented: $showVacationDetails) { VacationsView() }
        .onAppear { scheduleBaseline = scheduleSignature; effectiveDate = max(Date(), settings.latestContractStart) }
        .onChange(of: activeSection) { oldValue, newValue in
            if oldValue == .workTime && newValue != .workTime {
                autoRecalculateIfNeeded()
            } else if newValue == .workTime {
                scheduleBaseline = scheduleSignature
            }
        }
        .onDisappear { autoRecalculateIfNeeded() }
    }

    // MARK: - Recalcul automatique (à la fermeture de la section)

    /// Empreinte de la configuration d'horaires. Si elle change pendant que la
    /// section est ouverte, l'historique est recalculé automatiquement à sa fermeture.
    /// Le taux horaire n'en fait pas partie : il ne modifie aucun solde.
    private var scheduleSignature: String {
        let days = settings.dailyHoursByWeekday.map { String(format: "%.4f", $0) }.joined(separator: ",")
        let working = settings.workingDays.map { $0 ? "1" : "0" }.joined()
        return "\(settings.useCustomDailyHours)|\(settings.weeklyHours)|\(settings.standardDailyHours)|\(working)|\(days)"
    }

    private func autoRecalculateIfNeeded() {
        guard scheduleSignature != scheduleBaseline else { return }
        scheduleBaseline = scheduleSignature
        Task { @MainActor in
            // Le dépôt invalide les stats et rafraîchit Siri, le widget et la montre.
            do { try WorkDayRepository(modelContext: modelContext).recalculateOvertime() }
            catch { modelContext.rollback(); ErrorManager.shared.handle(error, context: "RecalculateOvertime") }
        }
    }

    // MARK: - Historique de l'horaire

    /// Passé à `editContract` : lors du tout premier réglage (aucun historique),
    /// sans journée avant la date d'effet, aucun ancien horaire n'est conservé (ce
    /// réglage vaut aussi pour les jours passés). Un historique existant est
    /// toujours prolongé, sans consulter cette fonction.
    private func hasEntriesBefore(_ date: Date) -> Bool {
        Self.hasEntries(before: date, in: modelContext)
    }

    /// Une journée (non supprimée) existe-t-elle avant le jour de `date` ?
    /// En cas d'erreur de lecture, on répond oui pour garder l'historique.
    static func hasEntries(before date: Date, in context: ModelContext, calendar: Calendar = .current) -> Bool {
        let start = calendar.startOfDay(for: date)
        var descriptor = FetchDescriptor<WorkDay>(predicate: #Predicate { !$0.isDeleted && $0.date < start })
        descriptor.fetchLimit = 1
        guard let found = try? context.fetch(descriptor) else { return true }
        return !found.isEmpty
    }

    // MARK: - Sub-views

    private var weeklyHoursRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("settings.workTime.weeklyHours".localized).font(.headline)
            Button(action: { weeklyHours = settings.weeklyHours; showingHoursPicker = true }) {
                HStack {
                    Text(HoursFormatter.decimalText(hours: settings.weeklyHours, fractionDigits: 1))
                        .font(.title).fontWeight(.semibold).foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "slider.horizontal.3").foregroundStyle(.blue)
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.blue.opacity(0.1)))
            }
        }
    }

    private var workingDaysRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("settings.workTime.workingDays".localized).font(.headline)
            VStack(spacing: 6) {
                ForEach(weekDays.indices, id: \.self) { index in
                    HStack {
                        Image(systemName: index < 5 ? "briefcase.fill" : "house.fill")
                            .foregroundStyle(index < 5 ? .blue : .orange).frame(width: 22)
                        Text(weekDays[index])
                        Spacer()
                        Toggle(weekDays[index], isOn: Binding(get: { settings.workingDays[index] }, set: { on in
                            // Le didSet de workingDays recalcule standardDailyHours à la valeur exacte.
                            settings.editContract(effective: effectiveDate, hasEntriesBefore: hasEntriesBefore) {
                                settings.workingDays[index] = on
                            }
                        }))
                            .labelsHidden()
                            .tint(index < 5 ? .blue : .orange)
                            .accessibilityLabel("settings.workTime.accessibility.workOn".localized(weekDays[index]))
                    }
                    .padding(.vertical, 6).padding(.horizontal, 10)
                    .background(RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)
                        .fill(settings.workingDays[index]
                              ? (index < 5 ? Color.blue.opacity(0.1) : Color.orange.opacity(0.1))
                              : DS.Surface.nested))
                }
            }
        }
    }

    private var dailyHoursRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("settings.workTime.dailyHours".localized).font(.headline)
            HStack {
                Text(HoursFormatter.decimalText(hours: calculatedDailyHours))
                    .font(.title3).fontWeight(.semibold)
                Text("settings.calculated".localized).font(.caption).foregroundStyle(.secondary)
            }
            .padding().frame(maxWidth: .infinity, alignment: .leading)
            .dsNestedSurface()
        }
    }

    // MARK: - Per-day schedule

    /// Bascule entre horaire uniforme (heures hebdo réparties) et horaire par jour.
    private var scheduleModeRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("settings.workTime.scheduleMode".localized).font(.headline)
            Picker("settings.workTime.scheduleMode".localized, selection: Binding(
                get: { settings.useCustomDailyHours },
                set: { newValue in
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        settings.editContract(effective: effectiveDate, hasEntriesBefore: hasEntriesBefore) { settings.useCustomDailyHours = newValue }
                    }
                }
            )) {
                Text("settings.workTime.mode.uniform".localized).tag(false)
                Text("settings.workTime.mode.perDay".localized).tag(true)
            }
            .pickerStyle(.segmented)
        }
    }

    /// Éditeur d'heures cibles jour par jour (Lun…Dim). 0 h = jour de repos.
    private var perDayHoursRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("settings.workTime.perDayHours".localized).font(.headline)

            VStack(spacing: 6) {
                ForEach(weekDays.indices, id: \.self) { index in
                    let hours = dayHours(index)
                    let isWorking = hours > 0
                    HStack(spacing: DS.Spacing.md) {
                        Image(systemName: index < 5 ? "briefcase.fill" : "house.fill")
                            .foregroundStyle(isWorking ? (index < 5 ? .blue : .orange) : .secondary)
                            .frame(width: 22)

                        Text(weekDays[index])

                        Spacer()

                        if isWorking {
                            Button { editingDay = DayHourSelection(id: index) } label: {
                                HStack(spacing: 4) {
                                    Text(settings.formatHours(hours))
                                        .fontWeight(.semibold).monospacedDigit()
                                    Image(systemName: "pencil").font(.caption2)
                                }
                                .foregroundStyle(.blue)
                                .padding(.vertical, 4).padding(.horizontal, 10)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.blue.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(weekDays[index]), \(HoursFormatter.spokenText(hours: hours))")
                        } else {
                            Text("settings.workTime.restDay".localized)
                                .font(.subheadline).foregroundStyle(.secondary)
                        }

                        Toggle("", isOn: Binding(
                            get: { isWorking },
                            set: { on in setDayWorking(index, on: on) }
                        ))
                        .labelsHidden()
                        .tint(index < 5 ? .blue : .orange)
                        .accessibilityLabel("settings.workTime.accessibility.workOn".localized(weekDays[index]))
                    }
                    .padding(.vertical, 6).padding(.horizontal, 10)
                    .background(RoundedRectangle(cornerRadius: DS.Radius.medium, style: .continuous)
                        .fill(isWorking
                              ? (index < 5 ? Color.blue.opacity(0.1) : Color.orange.opacity(0.1))
                              : DS.Surface.nested))
                }
            }

            HStack {
                Text("settings.workTime.weeklyTotal".localized)
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text(HoursFormatter.decimalText(hours: weeklyTotalHours, fractionDigits: 1))
                    .font(.headline).fontWeight(.semibold).monospacedDigit()
            }
            .padding()
            .dsNestedSurface()
        }
        .sheet(item: $editingDay) { selection in
            NavigationStack {
                DailyHoursPickerView(
                    dayName: weekDays[selection.id],
                    hours: dayHours(selection.id)
                ) { newValue in
                    setDayHours(selection.id, hours: newValue)
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func dayHours(_ index: Int) -> Double {
        let week = settings.dailyHoursByWeekday
        return (index >= 0 && index < week.count) ? week[index] : 0
    }

    private var weeklyTotalHours: Double {
        settings.dailyHoursByWeekday.reduce(0, +)
    }

    private func setDayHours(_ index: Int, hours: Double) {
        var week = settings.dailyHoursByWeekday
        while week.count < 7 { week.append(0) }
        guard index >= 0 && index < 7 else { return }
        let newValue = max(0, min(24, hours))
        // Valeur inchangée : aucune écriture, donc aucun historique de contrat créé.
        guard week[index] != newValue else { return }
        week[index] = newValue
        settings.editContract(effective: effectiveDate, hasEntriesBefore: hasEntriesBefore) { settings.dailyHoursByWeekday = week }
    }

    private func setDayWorking(_ index: Int, on: Bool) {
        if on {
            let current = dayHours(index)
            let fallback = settings.standardDailyHours > 0 ? settings.standardDailyHours : 8
            setDayHours(index, hours: current > 0 ? current : fallback)
        } else {
            setDayHours(index, hours: 0)
        }
    }

    // MARK: - Recalcul rétroactif

    /// Réapplique les horaires actuels à toutes les journées déjà enregistrées.
    private var recalculateRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                showRecalcConfirm = true
            } label: {
                HStack(spacing: DS.Spacing.md) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(.blue, in: RoundedRectangle(cornerRadius: 7))
                    Text("settings.workTime.recalculate".localized)
                        .fontWeight(.medium)
                        .foregroundStyle(.primary)
                    Spacer()
                    if isRecalculating {
                        ProgressView()
                    } else {
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
                .padding(.vertical, 10).padding(.horizontal, 12)
                .dsNestedSurface()
            }
            .buttonStyle(.plain)
            .disabled(isRecalculating)

            Text("settings.workTime.recalculate.help".localized)
                .font(.caption).foregroundStyle(.secondary)
        }
        .alert("settings.workTime.recalculate.confirmTitle".localized, isPresented: $showRecalcConfirm) {
            Button("action.cancel".localized, role: .cancel) {}
            Button("settings.workTime.recalculate".localized) { recalculateOvertime() }
        } message: {
            Text("settings.workTime.recalculate.confirmMessage".localized)
        }
        .alert("settings.workTime.recalculate.doneTitle".localized, isPresented: Binding(
            get: { recalcUpdatedCount != nil },
            set: { presented in if !presented { recalcUpdatedCount = nil } }
        )) {
            Button("action.done".localized, role: .cancel) { recalcUpdatedCount = nil }
        } message: {
            let count = recalcUpdatedCount ?? 0
            Text(SettingsPlural.key("settings.workTime.recalculate.done", count: Double(count), showsDecimals: false).localized(count))
        }
    }

    private func recalculateOvertime() {
        guard !isRecalculating else { return }
        isRecalculating = true
        Task { @MainActor in
            do {
                let count = try WorkDayRepository(modelContext: modelContext)
                    .recalculateOvertime().updatedCount
                Haptic.notification(.success)
                recalcUpdatedCount = count
            } catch {
                ErrorManager.shared.handle(error, context: "RecalculateOvertime")
            }
            isRecalculating = false
        }
    }

    /// Taux horaire brut, utilisé pour estimer la rémunération. 0 = désactivé.
    private var hourlyRateRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("settings.workTime.hourlyRate".localized).font(.headline)
            TextField(
                "settings.workTime.hourlyRate".localized,
                value: Binding(get: { settings.hourlyRate }, set: { rate in
                    settings.editContract(effective: effectiveDate, hasEntriesBefore: hasEntriesBefore) { settings.hourlyRate = max(0, rate) }
                }),
                format: .currency(code: Locale.current.currency?.identifier ?? "EUR")
            )
            .keyboardType(.decimalPad)
            .padding()
            .dsNestedSurface()
            Text("settings.workTime.hourlyRate.help".localized)
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var vacationDaysRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("settings.vacation.annualDays".localized).font(.headline)
            HStack(spacing: 15) {
                VStack(alignment: .center) {
                    Text("\(settings.annualVacationDays)").font(.title).fontWeight(.bold).foregroundStyle(.orange)
                    Text("settings.vacation.total".localized).font(.caption).foregroundStyle(.secondary)
                }.frame(width: 60)
                Spacer()
                Button(action: { if settings.annualVacationDays > 0 { settings.annualVacationDays -= 1 } }) {
                    Image(systemName: "minus.circle.fill").font(.title2).foregroundStyle(.red)
                }
                Button(action: {
                    if settings.annualVacationDays < 50 {
                        settings.annualVacationDays += 1
                        if settings.annualVacationDays == 50 {
                            withAnimation { showConfetti = true }
                            Task {
                                try? await Task.sleep(for: .seconds(3))
                                withAnimation { showConfetti = false }
                            }
                        }
                    }
                }) {
                    Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(.green)
                }
            }
            .padding().background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.1)))

            VStack(alignment: .leading, spacing: 8) {
                // Phrases complètes traduites : ponctuation et ordre propres à chaque langue.
                HStack {
                    Text("settings.vacation.entitlementAndCarryIn".localized(
                        (yearlyVacationStats.annual).decimalText(1),
                        (yearlyVacationStats.carryIn).decimalText(1)
                    ))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                HStack {
                    Text("settings.vacation.usedValue".localized((yearlyVacationStats.used).decimalText(1)))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("settings.vacation.remainingValue".localized((yearlyVacationStats.remaining).decimalText(1)))
                        .foregroundStyle(.orange).fontWeight(.medium)
                }.font(.subheadline)
                ProgressView(value: yearlyVacationStats.used,
                             total: max(1, yearlyVacationStats.annual + yearlyVacationStats.carryIn))
                    .tint(.orange).scaleEffect(x: 1, y: 1.5, anchor: .center)
                Button(action: { showVacationDetails = true }) {
                    Text("settings.vacation.viewDetails".localized).font(.subheadline).foregroundStyle(.blue)
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 10).stroke(Color.blue, lineWidth: 1))
                }
            }
        }
    }

    private var advancedVacationRow: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("settings.vacation.advancedConfig".localized).font(.headline)
            VStack(spacing: 15) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("settings.vacation.hireDate".localized).font(.subheadline).fontWeight(.medium)
                    DatePicker("settings.vacation.hireDate".localized, selection: $settings.vacationStartDate,
                               displayedComponents: [.date])
                        .datePickerStyle(.compact).padding()
                        .dsNestedSurface()
                    Text("settings.vacation.hireDateHelp".localized)
                        .font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("settings.vacation.initialBalance".localized).font(.subheadline).fontWeight(.medium)
                        Spacer()
                        Picker("settings.vacation.unit".localized, selection: $initialBalanceUnit) {
                            ForEach(BalanceUnit.allCases) { unit in
                                Text(unit.label).tag(unit)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 150)
                    }
                    HStack {
                        if initialBalanceUnit == .days {
                            TextField("", value: $settings.initialVacationDays,
                                      format: .number.precision(.fractionLength(0...2)))
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder).frame(width: 80)
                            Text("settings.vacation.unitDays".localized).foregroundStyle(.secondary)
                            Spacer()
                            Stepper("", value: $settings.initialVacationDays, in: 0...50, step: 0.5)
                                .labelsHidden()
                        } else {
                            TextField("", value: Binding(
                                get: { settings.initialVacationDays * settings.standardDailyHours },
                                set: { newHours in
                                    let daily = settings.standardDailyHours
                                    settings.initialVacationDays = daily > 0 ? (newHours / daily) : 0
                                }
                            ), format: .number.precision(.fractionLength(0...2)))
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder).frame(width: 80)
                            Text("settings.vacation.unitHours".localized).foregroundStyle(.secondary)
                            Spacer()
                            Stepper("", value: Binding(
                                get: { settings.initialVacationDays * settings.standardDailyHours },
                                set: { newHours in
                                    let daily = settings.standardDailyHours
                                    settings.initialVacationDays = daily > 0 ? (newHours / daily) : 0
                                }
                            ), in: 0...(50 * max(1, settings.standardDailyHours)), step: max(0.5, settings.standardDailyHours / 2))
                                .labelsHidden()
                        }
                    }
                    .padding().dsNestedSurface()

                    // Équivalence dans l'autre unité (singulier pour exactement 1)
                    Text(initialBalanceUnit == .days
                         ? equivalentText("settings.vacation.equivalentHoursCount",
                                          value: settings.initialVacationDays * settings.standardDailyHours)
                         : equivalentText("settings.vacation.equivalentDaysCount",
                                          value: settings.initialVacationDays))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            let calendar = Calendar.current
            let startYear = calendar.component(.year, from: settings.vacationStartDate)
            let currentYear = calendar.component(.year, from: Date())
            VStack(alignment: .leading, spacing: 4) {
                // Phrases complètes par forme de pluriel : ni unité collée, ni mot passé
                // en minuscules (« Übertrag » garde sa majuscule en allemand).
                Text(SettingsPlural.key("settings.vacation.summary.initialBalance",
                                        count: settings.initialVacationDays, showsDecimals: true)
                    .localized(
                        startYear,
                        settings.initialVacationDays.decimalText(1),
                        HoursFormatter.decimalText(hours: settings.initialVacationDays * settings.standardDailyHours,
                                                   fractionDigits: 1)
                    ))
                if currentYear > startYear {
                    Text(SettingsPlural.key("settings.vacation.summary.followingYears",
                                            count: Double(settings.annualVacationDays), showsDecimals: false)
                        .localized(startYear + 1, settings.annualVacationDays))
                }
                Text("settings.vacation.summary.carryover".localized).foregroundStyle(.secondary)
            }
            .font(.caption).foregroundStyle(.blue).padding()
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.blue.opacity(0.1)))

            Divider()
            initialOvertimeRow
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.green.opacity(0.05))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.green.opacity(0.3), lineWidth: 1))
        )
    }
}

// MARK: - Solde d'heures sup de départ

extension WorkTimeSettingsSection {
    /// Solde d'heures sup reporté d'un ancien suivi ou de l'employeur, saisi comme
    /// le solde de congés de départ. Négatif si des heures restent à rattraper.
    var initialOvertimeRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("settings.overtime.initialBalance".localized).font(.subheadline).fontWeight(.medium)
            HStack {
                TextField("", value: $settings.initialOvertimeHours,
                          format: .number.precision(.fractionLength(0...2)))
                    // Clavier avec le signe « - » : le solde peut être négatif.
                    .keyboardType(.numbersAndPunctuation).textFieldStyle(.roundedBorder).frame(width: 80)
                    .accessibilityLabel("settings.overtime.initialBalance".localized)
                Text("settings.vacation.unitHours".localized).foregroundStyle(.secondary)
                Spacer()
                Stepper("settings.overtime.initialBalance".localized,
                        value: $settings.initialOvertimeHours, in: -2000...2000, step: 0.5)
                    .labelsHidden()
            }
            .padding().dsNestedSurface()

            // Valeur affichée comme ailleurs dans l'app (« +12h30 » ou « +12.50 h »).
            Text(WorkTimeCalculations.formattedSignedSecondsRounded(settings.initialOvertimeSeconds))
                .font(.caption).monospacedDigit()
                .foregroundStyle(DS.Colors.balance(Double(settings.initialOvertimeSeconds)))
                .accessibilityHidden(true)
            Text("settings.overtime.initialBalanceHelp".localized)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // Date du solde : un solde communiqué par l'employeur contient déjà les
            // heures saisies avant cette date, elles ne sont pas comptées une seconde fois.
            Toggle("settings.overtime.balanceDateToggle".localized, isOn: initialOvertimeDateEnabled)
                .font(.subheadline)
            if let balanceDate = settings.initialOvertimeDate {
                DatePicker("settings.overtime.balanceDate".localized,
                           selection: initialOvertimeDateSelection(default: balanceDate),
                           displayedComponents: .date)
                    .font(.subheadline)
            }
            Text("settings.overtime.balanceDateHelp".localized)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: settings.initialOvertimeHours) {
            refreshOvertimeSummary()
        }
        .onChange(of: settings.initialOvertimeDate) {
            refreshOvertimeSummary()
        }
    }

    /// Activation de la date du solde ; par défaut la veille (solde à la fin d'hier).
    private var initialOvertimeDateEnabled: Binding<Bool> {
        Binding(
            get: { settings.initialOvertimeDate != nil },
            set: { isOn in
                let calendar = Calendar.current
                let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date()))
                settings.initialOvertimeDate = isOn ? yesterday : nil
            }
        )
    }

    /// Date du solde, ramenée au début du jour.
    private func initialOvertimeDateSelection(default balanceDate: Date) -> Binding<Date> {
        Binding(
            get: { settings.initialOvertimeDate ?? balanceDate },
            set: { settings.initialOvertimeDate = Calendar.current.startOfDay(for: $0) }
        )
    }

    /// Le solde affiché par Siri, le widget et la montre inclut ce réglage :
    /// on les rafraîchit une fois la saisie terminée (aucune journée n'a changé).
    private func refreshOvertimeSummary() {
        overtimeRefreshTask?.cancel()
        overtimeRefreshTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            SiriSummaryCacheService().refresh(using: modelContext)
        }
    }

    /// « ≈ 8,2 heures » / « ≈ 1,0 jour » : forme du pluriel choisie selon la valeur affichée.
    func equivalentText(_ baseKey: String, value: Double) -> String {
        SettingsPlural.key(baseKey, count: value, showsDecimals: true).localized(value.decimalText(1))
    }
}

// MARK: - Pluriels des réglages

/// Choix de la forme de pluriel des clés déclinées en « .one » / « .other ».
/// Même règle que le PDF (`PDFService.usesSingular`), selon la langue de l'app :
/// français, singulier sous 2 (« 0 journée », « 1,5 jour ») ; anglais et allemand,
/// singulier seulement pour 1 écrit sans décimale (« 1 day » mais « 1.0 days »).
enum SettingsPlural {
    /// Langue de l'app (et non du téléphone) : la forme suit la traduction affichée.
    static var appLanguage: Locale {
        Locale(identifier: Bundle.main.preferredLocalizations.first ?? "fr")
    }

    /// - Parameter showsDecimals: vrai si la valeur est affichée avec une décimale.
    static func key(
        _ baseKey: String,
        count: Double,
        showsDecimals: Bool,
        locale: Locale = SettingsPlural.appLanguage
    ) -> String {
        // Valeur telle qu'affichée : 1,96 s'écrit « 2,0 » et prend le pluriel.
        let displayed = showsDecimals ? (count * 10).rounded() / 10 : count.rounded()
        let singular = PDFService.usesSingular(displayed, showsDecimals: showsDecimals, locale: locale)
        return baseKey + (singular ? ".one" : ".other")
    }
}

// MARK: - Valeur du sélecteur par jour

/// Conversion entre les heures décimales enregistrées et les roues heures/minutes
/// du sélecteur par jour (minutes de 1 en 1 : 8h12 reste 8h12).
enum DailyHoursPickerValue {
    /// Heures et minutes montrées par les roues, arrondies à la minute (0 à 24 h).
    static func components(hours: Double) -> (hours: Int, minutes: Int) {
        let clamped = hours.isFinite ? max(0, min(24, hours)) : 0
        let totalMinutes = Int((clamped * 60).rounded())
        return (totalMinutes / 60, totalMinutes % 60)
    }

    /// Valeur à enregistrer, ou nil si les roues montrent encore la valeur d'origine :
    /// celle-ci est alors gardée telle quelle (pas d'arrondi, pas d'historique de contrat).
    static func valueToSave(original: Double, hours: Int, minutes: Int) -> Double? {
        let initial = components(hours: original)
        guard hours != initial.hours || minutes != initial.minutes else { return nil }
        return min(24, Double(max(0, hours)) + Double(max(0, minutes)) / 60.0)
    }
}

private struct DayHourSelection: Identifiable {
    let id: Int
}

/// Sélecteur d'heures cibles pour un jour donné (0–24 h, minutes de 1 en 1).
private struct DailyHoursPickerView: View {
    let dayName: String
    let originalHours: Double
    let onSave: (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .largeTitle) private var valueFontSize: CGFloat = 52
    @State private var hourSelection: Int
    @State private var minuteSelection: Int

    private let minuteSteps = Array(0...59)

    init(dayName: String, hours: Double, onSave: @escaping (Double) -> Void) {
        self.dayName = dayName
        self.originalHours = hours
        self.onSave = onSave
        let initial = DailyHoursPickerValue.components(hours: hours)
        _hourSelection = State(initialValue: initial.hours)
        _minuteSelection = State(initialValue: initial.minutes)
    }

    private var selectedHours: Double {
        DailyHoursPickerValue.valueToSave(original: originalHours, hours: hourSelection, minutes: minuteSelection)
            ?? originalHours
    }

    var body: some View {
        VStack(spacing: 20) {
            Text(formattedValue)
                .font(.system(size: valueFontSize, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(.blue)
                .contentTransition(.numericText())
                .padding(.top, 8)

            HStack(spacing: 0) {
                Picker("settings.workTime.hours".localized, selection: $hourSelection) {
                    ForEach(0...24, id: \.self) { value in
                        Text("\(value) \("time.hours.short".localized)").tag(value)
                    }
                }
                .pickerStyle(.wheel).frame(maxWidth: .infinity).clipped()

                Picker("settings.workTime.minutes".localized, selection: $minuteSelection) {
                    ForEach(minuteSteps, id: \.self) { value in
                        Text(String(format: "%02d min", value)).tag(value)
                    }
                }
                .pickerStyle(.wheel).frame(maxWidth: .infinity).clipped()
            }
            .frame(height: 170)

            Button {
                // Rien n'est enregistré si les roues n'ont pas changé de valeur.
                if let newValue = DailyHoursPickerValue.valueToSave(
                    original: originalHours, hours: hourSelection, minutes: minuteSelection) {
                    onSave(newValue)
                }
                dismiss()
            } label: {
                Text("action.save".localized)
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .buttonStyle(.glassProminent)

            Spacer(minLength: 0)
        }
        .padding()
        .navigationTitle(dayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("action.cancel".localized) { dismiss() }
            }
        }
    }

    private var formattedValue: String {
        if UserSettings.shared.useDecimalHours {
            return HoursFormatter.decimalText(hours: selectedHours)
        }
        return WorkTimeCalculations.hoursMinutesText(hours: selectedHours)
    }
}

#Preview {
    WorkTimeSettingsSection(
        settings: UserSettings.shared,
        activeSection: .constant(.workTime),
        showConfetti: .constant(false)
    )
    .padding()
    .modelContainer(for: WorkDay.self, inMemory: true)
}
