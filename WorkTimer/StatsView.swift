import SwiftUI
import SwiftData

private struct StatsLoadIdentity: Hashable {
    let year: Int
    let revision: Int
}

struct StatsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedYear: Int
    @State private var statsRevision = 0
    let settings = UserSettings.shared

    init() {
        let currentYear = Calendar.current.component(.year, from: Date())
        _selectedYear = State(initialValue: currentYear)
    }

    @State private var yearlyStats: YearStats = .empty
    @State private var monthlyStats: [MonthStats] = []

    @State private var showCharts = false
    @State private var showPaywall = false
    /// Saisie d'une journée depuis l'état vide.
    @State private var showAddWorkDayView = false

    /// Du plus récent au plus ancien : le mois en cours est en haut.
    private var activeMonthlyStats: [MonthStats] {
        monthlyStats.filter(\.hasActivity).sorted { $0.month > $1.month }
    }

    private var chartPoints: [StatsOvertimeChart.Point] {
        StatsOvertimeChart.points(year: selectedYear, months: monthlyStats)
    }

    private var summaryColumns: [GridItem] {
        dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: 150), spacing: DS.Spacing.md)]
    }

    var body: some View {
        VStack(spacing: 0) {
            yearSelector
                .padding(.horizontal)
                .padding(.vertical, DS.Spacing.sm)
                .dsReadableWidth()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: DS.Spacing.lg) {
                    annualSummary

                    if !activeMonthlyStats.isEmpty && !chartPoints.isEmpty {
                        StatsOvertimeChart(points: chartPoints) {
                            if StoreManager.shared.isPro { showCharts = true } else { showPaywall = true }
                        }
                        .equatable()
                    }

                    if activeMonthlyStats.isEmpty {
                        EmptyStateView(
                            icon: "chart.bar.xaxis",
                            title: String(format: "stats.noData".localized, selectedYear),
                            subtitle: "stats.noDataHelp".localized,
                            // Comme Journées : le bouton ouvre la saisie d'une journée.
                            actionTitle: "empty.noWorkDays.action".localized,
                            action: { showAddWorkDayView = true },
                            iconColors: [.blue, .cyan]
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, DS.Spacing.xl)
                    }

                    ForEach(activeMonthlyStats) { monthStat in
                        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                            HStack {
                                Text(monthStat.monthName)
                                    .font(.headline)
                                Spacer()
                                if monthStat.workDays > 0 {
                                    Text(formatWholeDays(monthStat.workDays))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityAddTraits(.isHeader)

                            MonthStatContent(
                                monthStat: monthStat,
                                formattedHours: WorkTimeCalculations.formattedHoursRounded(monthStat.totalHours),
                                formattedOvertime: WorkTimeCalculations.formattedSecondsRounded(monthStat.overtimeSeconds),
                                formattedVacation: formatVacationWithHours(monthStat.vacationDays),
                                formattedSickDays: formatWholeDays(monthStat.sickDays),
                                formattedBonus: settings.formatCurrency(monthStat.totalBonus),
                                formattedEarnings: (settings.isHourlyRateEnabled || monthStat.grossEarnings > monthStat.totalBonus)
                                    ? settings.formatCurrency(monthStat.grossEarnings)
                                    : nil,
                                overtimeSeconds: monthStat.overtimeSeconds
                            )
                            .equatable()
                            .padding(DS.Spacing.lg)
                            .dsContentSurface()
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.top, DS.Spacing.sm)
                .padding(.bottom, DS.Spacing.xl)
                // iPad : colonne de lecture centrée, la zone de défilement reste pleine largeur.
                .dsReadableWidth()
            }
            .refreshable {
                StatsCache.shared.invalidateYear(selectedYear)
                statsRevision += 1
            }
        }
        .dsScreenBackground(.blue)
        .navigationTitle("navigation.stats".localized)
        .navigationBarTitleDisplayMode(.inline)
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .sensoryFeedback(.selection, trigger: selectedYear)
        .task(id: StatsLoadIdentity(year: selectedYear, revision: statsRevision)) {
            loadStats(for: selectedYear)
        }
        // Journées enregistrées ici ou reçues d'iCloud : relecture (lecture seule).
        .onReceive(NotificationCenter.default.publisher(for: .workDaysDidChange)) { _ in
            statsRevision += 1
        }
        // L'année en cours est comptée jusqu'à aujourd'hui : relecture au retour au
        // premier plan et à minuit (le cache d'un autre jour est ignoré).
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active { statsRevision += 1 }
        }
        .task {
            for await _ in NotificationCenter.default.notifications(named: .NSCalendarDayChanged) {
                statsRevision += 1
            }
        }
        .sheet(isPresented: $showCharts) {
            NavigationStack {
                ChartsView().environment(\.modelContext, modelContext)
            }
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView()
        }
        // L'enregistrement publie `.workDaysDidChange` : les statistiques se rechargent.
        .sheet(isPresented: $showAddWorkDayView) {
            NavigationStack {
                AddEditWorkDayView(workDay: WorkDay(date: newWorkDayDate, type: .work))
            }
            .environment(\.modelContext, modelContext)
        }
    }

    /// Date proposée : aujourd'hui si l'année affichée est l'année en cours,
    /// sinon le 1er janvier de l'année affichée.
    private var newWorkDayDate: Date {
        let calendar = Calendar.current
        let today = Date()
        guard calendar.component(.year, from: today) != selectedYear,
              let firstDay = calendar.date(from: DateComponents(year: selectedYear, month: 1, day: 1))
        else { return calendar.startOfDay(for: today) }
        return firstDay
    }

    private var annualSummary: some View {
        VStack(spacing: DS.Spacing.md) {
            LazyVGrid(columns: summaryColumns, spacing: DS.Spacing.md) {
                StatCard(
                    icon: "clock",
                    iconColor: .blue,
                    value: WorkTimeCalculations.formattedHoursRounded(yearlyStats.totalHours),
                    title: "stats.totalHours".localized
                )
                .equatable()
                .padding(DS.Spacing.lg)
                .dsContentSurface()

                StatCard(
                    icon: yearlyStats.overtimeSeconds == 0 ? "equal.circle" : yearlyStats.overtimeSeconds > 0 ? "arrow.up.circle" : "arrow.down.circle",
                    iconColor: DS.Colors.balance(Double(yearlyStats.overtimeSeconds)),
                    value: WorkTimeCalculations.formattedSecondsRounded(yearlyStats.overtimeSeconds),
                    title: yearlyStats.overtimeSeconds < 0 ? "stats.missingHours".localized : "stats.overtimeHours".localized,
                    valueColor: DS.Colors.balance(Double(yearlyStats.overtimeSeconds))
                )
                .equatable()
                .padding(DS.Spacing.lg)
                .dsContentSurface()
            }

            VStack(spacing: DS.Spacing.md) {
                StatSummaryRow(icon: WorkDayType.work.icon, title: "stats.workDays".localized, value: formatWholeDays(yearlyStats.workDays))
                Divider()
                StatSummaryRow(icon: WorkDayType.vacation.icon, title: "stats.vacationDays".localized, value: formatDaysValue(yearlyStats.vacationDays), subtitle: formatDaysAsHours(yearlyStats.vacationDays))
                Divider()
                StatSummaryRow(icon: WorkDayType.sickLeave.icon, title: "stats.sickDays".localized, value: formatWholeDays(yearlyStats.sickDays))
                // Bonus seulement s'il y en a : « CHF 0 » n'apprend rien.
                if yearlyStats.totalBonus != 0 {
                    Divider()
                    StatSummaryRow(icon: "banknote", title: "stats.bonus".localized, value: settings.formatCurrency(yearlyStats.totalBonus))
                }
                if settings.isHourlyRateEnabled || yearlyStats.grossEarnings > yearlyStats.totalBonus {
                    Divider()
                    StatSummaryRow(
                        icon: "banknote",
                        title: "stats.earnings".localized,
                        value: settings.formatCurrency(yearlyStats.grossEarnings)
                    )
                }
            }
            .padding(DS.Spacing.lg)
            .dsContentSurface()
        }
    }

    private var yearSelector: some View {
        PeriodNavigator(
            title: String(selectedYear),
            previousLabel: "accessibility.previousYear".localized,
            nextLabel: "accessibility.nextYear".localized,
            previousHint: String(format: "accessibility.yearStats".localized, selectedYear - 1),
            nextHint: String(format: "accessibility.yearStats".localized, selectedYear + 1),
            titleAccessibilityLabel: String(format: "accessibility.yearStats".localized, selectedYear),
            canGoPrevious: selectedYear > 2000,
            canGoNext: selectedYear < 2100,
            onPrevious: {
                guard selectedYear > 2000 else { return }
                withAnimation(reduceMotion ? nil : DS.Animation.navigation) { selectedYear -= 1 }
            },
            onNext: {
                guard selectedYear < 2100 else { return }
                withAnimation(reduceMotion ? nil : DS.Animation.navigation) { selectedYear += 1 }
            }
        )
    }

    // MARK: - Formatting

    private func formatDaysValue(_ days: Double) -> String {
        days.decimalText(1) + " " + "time.days.short".localized
    }

    private func formatVacationWithHours(_ days: Double) -> String {
        "\(formatDaysValue(days)) (\(formatDaysAsHours(days)))"
    }

    private func formatWholeDays(_ days: Int) -> String {
        let unit = days == 1 ? "time.day".localized : "time.days".localized
        return "\(days) \(unit)"
    }

    /// Jours convertis en heures (formateur partagé).
    private func formatDaysAsHours(_ days: Double) -> String {
        WorkTimeCalculations.formattedDaysAsHours(days)
    }

    // MARK: - Calculations

    private func loadStats(for year: Int) {
        let calculated = StatsCalculationService.stats(for: year) { start, end in
            fetchWorkDays(from: start, to: end, order: .forward)
        }

        withAnimation(reduceMotion ? nil : DS.Animation.appear) {
            yearlyStats = calculated.year
            monthlyStats = calculated.months
        }
    }

    private func fetchWorkDays(from startDate: Date, to endDate: Date, order: SortOrder) -> [WorkDay] {
        var descriptor = FetchDescriptor<WorkDay>(
            predicate: #Predicate<WorkDay> {
                $0.date >= startDate && $0.date < endDate && !$0.isDeleted
            },
            sortBy: [SortDescriptor(\.date, order: order)]
        )
        descriptor.propertiesToFetch = [
            \.id, \.date, \.typeRawValue, \.totalHours,
            \.overtimeSeconds, \.bonusAmount, \.isDeleted
        ]

        do {
            return try modelContext.fetch(descriptor)
        } catch {
            AppLogger.error("Stats fetch failed", category: AppLogger.data, error: error)
            return []
        }
    }
}

#Preview {
    NavigationStack {
        StatsView()
            .modelContainer(for: WorkDay.self, inMemory: true)
    }
}

#if DEBUG
#Preview("Données d'exemple") {
    NavigationStack {
        StatsView()
            .modelContainer(try! DisplayPreviewData.makeContainer())
    }
    .transaction { transaction in
        transaction.animation = nil
        transaction.disablesAnimations = true
    }
}
#endif
