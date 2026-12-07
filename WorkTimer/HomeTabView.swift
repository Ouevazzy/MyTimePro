import SwiftUI
import SwiftData

struct HomeTabView: View {
    // MARK: - Environment & State Properties
    @Environment(\.modelContext) private var modelContext

    // Seuls les jours de congé — nécessaires pour le calcul multi-année du report
    @Query(filter: #Predicate<WorkDay> {
        !$0.isDeleted &&
        ($0.typeRawValue == "workDayType.vacation" || $0.typeRawValue == "workDayType.halfDayVacation")
    }, sort: \WorkDay.date) private var vacationWorkDays: [WorkDay]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Le solde suit la taille de texte choisie par l'utilisateur.
    @ScaledMetric(relativeTo: .largeTitle) private var heroFontSize: CGFloat = DS.Font.statDisplay

    // MARK: - State Properties
    @State private var selectedYear: Int
    @State private var selectedMonth: Int
    @State private var selectedWeek: Date
    @State private var animateCards = false
    @AppStorage("entryCheck.showOnHome") private var showEntryCheck = true
    @State private var entryCheckCount = 0
    @State private var showEntryCheckSheet = false

    // Stats en cache — calculées via FetchDescriptor, jamais itérées dans body
    /// Année affichée jusqu'à aujourd'hui inclus (entrées futures ignorées) :
    /// heures travaillées et variation du solde sur l'année seule.
    @State private var yearlyStats: (totalHours: Double, overtimeSeconds: Int) = (0, 0)
    /// Soldes des entrées antérieures à l'année affichée (report des années précédentes).
    @State private var overtimeBeforeYearSeconds = 0
    @State private var monthlyStats: (totalHours: Double, overtimeSeconds: Int) = (0, 0)
    @State private var weeklyStats: (totalHours: Double, overtimeSeconds: Int) = (0, 0)
    @State private var vacationStats: (used: Double, remaining: Double, carryIn: Double, annual: Double) = (0, 0, 0, 0)
    @State private var isCurrentYearStartYear: Bool = false

    // MARK: - Constants
    let settings = UserSettings.shared

    // MARK: - Initialization
    init() {
        let currentDate = Date()
        let calendar = Calendar.current
        _selectedYear = State(initialValue: calendar.component(.year, from: currentDate))
        _selectedMonth = State(initialValue: calendar.component(.month, from: currentDate))
        _selectedWeek = State(initialValue: currentDate)
    }

    // MARK: - Body
    var body: some View {
        ScrollView {
            VStack(spacing: DS.Spacing.lg) {
                if LiveTimerCard.isVisible(
                    settingEnabled: settings.showLiveTimer,
                    sessionActive: TimerManager.shared.isActive
                ) {
                    LiveTimerCard()
                        .cardAppear(index: 0, animate: animateCards, reduceMotion: reduceMotion)
                }

                if showEntryCheck && entryCheckCount > 0 {
                    EntryCheckCard(count: entryCheckCount) { showEntryCheckSheet = true }
                }

                heroCard
                    .cardAppear(index: 1, animate: animateCards, reduceMotion: reduceMotion)

                statsCard(
                    title: "stats.currentWeek".localized,
                    icon: "briefcase",
                    color: .blue,
                    stats: weeklyStats,
                    showMissing: true
                )
                .cardAppear(index: 2, animate: animateCards, reduceMotion: reduceMotion)

                statsCard(
                    title: "stats.currentMonth".localized,
                    icon: "calendar.badge.clock",
                    color: .blue,
                    stats: monthlyStats,
                    showMissing: true
                )
                .cardAppear(index: 3, animate: animateCards, reduceMotion: reduceMotion)

                VacationSection(
                    stats: vacationStats,
                    isStartYear: isCurrentYearStartYear
                )
                .cardAppear(index: 4, animate: animateCards, reduceMotion: reduceMotion)
            }
            .padding(.horizontal)
            .padding(.top, DS.Spacing.sm)
            .padding(.bottom, DS.Spacing.xl)
            // iPad : largeur de lecture limitée, contenu centré.
            .dsReadableWidth()
        }
        .accessibilityIdentifier("home.content")
        .dsScreenBackground(.blue)
        .quickAddToolbar()
        .navigationTitle("navigation.home".localized)
        .navigationBarTitleDisplayMode(.large)
        .onAppear {
            Analytics.shared.logScreenView("home")
            updateCurrentPeriod()
            loadStats()
            animateCards = true
        }
        .refreshable {
            updateCurrentPeriod()
            loadStats()
        }
        .sheet(isPresented: $showEntryCheckSheet, onDismiss: loadStats) {
            NavigationStack { EntryCheckView() }
        }
        // Saisie locale, suppression ou import iCloud : WorkDayRepository publie
        // `.workDaysDidChange`. loadStats ne fait que lire, rien n'est republié.
        .onReceive(NotificationCenter.default.publisher(for: .workDaysDidChange)) { _ in
            loadStats()
        }
        // La date du solde de départ change les entrées comptées dans le report.
        .onChange(of: settings.initialOvertimeDate) {
            loadStats()
        }
    }

    // MARK: - Hero & Cards

    /// Solde cumulé à la fin de l'année affichée : solde de départ des réglages,
    /// report des années précédentes et variation de l'année (voir OvertimeBalance).
    /// Le solde de départ est lu ici pour que la carte suive aussitôt le réglage.
    private var cumulativeOvertimeSeconds: Int {
        settings.initialOvertimeSeconds + overtimeBeforeYearSeconds + yearlyStats.overtimeSeconds
    }

    /// Carte héro : le solde cumulé d'heures supplémentaires, la donnée la plus
    /// consultée, en très grand. Il ne repart pas à zéro au 1er janvier.
    private var heroCard: some View {
        let balanceSeconds = cumulativeOvertimeSeconds
        let isPositive = balanceSeconds >= 0
        let balanceColor = DS.Colors.balance(Double(balanceSeconds))

        return VStack(spacing: DS.Spacing.xs) {
            Text(isPositive
                 ? "stats.overtimeHours".localized
                 : "stats.missingHours".localized)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)

            HStack(spacing: DS.Spacing.sm) {
                Image(systemName: balanceSeconds == 0
                      ? "equal.circle"
                      : isPositive ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                    .font(.title2)
                    .foregroundStyle(balanceColor)
                    .accessibilityHidden(true)
                Text(WorkTimeCalculations.formattedSecondsRounded(balanceSeconds))
                    .font(.system(size: heroFontSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(balanceColor)
                    .contentTransition(.numericText(countsDown: !isPositive))
                    // Le titre indique déjà le sens ; VoiceOver lit la durée longue.
                    .accessibilityLabel(WorkTimeCalculations.spokenSeconds(abs(balanceSeconds)))
            }

            // Variation du solde sur l'année seule et heures de l'année (plus de carte
            // « Année » en double en bas de l'écran).
            Text("home.hero.yearChange".localized(
                String(selectedYear),
                WorkTimeCalculations.formattedSignedSecondsRounded(yearlyStats.overtimeSeconds),
                WorkTimeCalculations.formattedHoursRounded(yearlyStats.totalHours)
            ))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(DS.Colors.secondaryText)
                .accessibilityLabel("home.hero.yearChange".localized(
                    String(selectedYear),
                    WorkTimeCalculations.spokenSignedSeconds(yearlyStats.overtimeSeconds),
                    WorkTimeCalculations.spokenHours(yearlyStats.totalHours)
                ))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DS.Spacing.xl)
        .padding(.horizontal)
        .dsContentSurface(cornerRadius: DS.Radius.large)
        .accessibilityElement(children: .combine)
    }

    private func statsCard(
        title: String,
        icon: String,
        color: Color,
        stats: (totalHours: Double, overtimeSeconds: Int),
        showMissing: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            SectionHeader(title: title, icon: icon, color: color)
            StatsRow(stats: stats, showMissing: showMissing)
                .equatable()
        }
        .padding()
        .dsContentSurface(cornerRadius: DS.Radius.card)
    }

    // MARK: - Stats Loading

    private func loadStats() {
        let calendar = Calendar.current

        let startOfYear = calendar.date(from: DateComponents(year: selectedYear))!
        let endOfYear = calendar.date(byAdding: DateComponents(year: 1), to: startOfYear)!
        let startOfMonth = calendar.date(from: DateComponents(year: selectedYear, month: selectedMonth))!
        let endOfMonth = calendar.date(byAdding: DateComponents(month: 1), to: startOfMonth)!
        let weekComponents = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: selectedWeek)
        let startOfWeek = calendar.date(from: weekComponents)!
        let endOfWeek = calendar.date(byAdding: .day, value: 7, to: startOfWeek)!
        let fetchStart = min(startOfYear, startOfMonth, startOfWeek)
        let fetchEnd = max(endOfYear, endOfMonth, endOfWeek)
        let days = fetchWorkDays(from: fetchStart, to: fetchEnd)
        // Année en cours : jusqu'à aujourd'hui inclus, les entrées futures ne comptent pas
        // encore dans le solde. Années passées : jusqu'au 31 décembre.
        let yearCountedEnd = OvertimeBalance.countedEnd(forYear: selectedYear, calendar: calendar) ?? endOfYear
        let newYearlyStats = WorkTimeCalculations.activePeriodStats(from: days, startDate: startOfYear, endDate: yearCountedEnd)
        // Report des années précédentes, compté depuis la date du solde de départ si elle est fixée.
        let newOvertimeBeforeYear = (try? OvertimeBalance.carryInSeconds(
            year: selectedYear,
            balanceDate: settings.initialOvertimeDate,
            in: modelContext,
            calendar: calendar
        )) ?? 0
        let newMonthlyStats = WorkTimeCalculations.activePeriodStats(from: days, startDate: startOfMonth, endDate: endOfMonth)
        let newWeeklyStats = WorkTimeCalculations.activePeriodStats(from: days, startDate: startOfWeek, endDate: endOfWeek)

        withAnimation(reduceMotion ? nil : DS.Animation.navigation) {
            yearlyStats = newYearlyStats
            overtimeBeforeYearSeconds = newOvertimeBeforeYear
            monthlyStats = newMonthlyStats
            weeklyStats = newWeeklyStats
        }

        updateVacationStats()
        updateEntryCheck()
    }

    private func updateEntryCheck() {
        guard StoreManager.shared.isPro, showEntryCheck else {
            entryCheckCount = 0
            return
        }
        let ignored = EntryCheck.ignored()
        let issues = (try? EntryCheck.load(in: modelContext, region: settings.activeHolidayRegion)) ?? []
        entryCheckCount = issues.filter { !ignored.contains($0.id) }.count
    }

    private func fetchWorkDays(from startDate: Date, to endDate: Date) -> [WorkDay] {
        let predicate = #Predicate<WorkDay> {
            $0.date >= startDate &&
            $0.date < endDate &&
            !$0.isDeleted
        }
        var descriptor = FetchDescriptor<WorkDay>(predicate: predicate)
        descriptor.propertiesToFetch = [
            \.date, \.typeRawValue, \.totalHours,
            \.overtimeSeconds, \.isDeleted
        ]
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    private func updateVacationStats() {
        let calendar = Calendar.current
        let currentYear = calendar.component(.year, from: Date())
        let startYear = calendar.component(.year, from: settings.vacationStartDate)
        let entitlement = Double(settings.annualVacationDays)
        let stats = VacationCalculations.remainingStats(for: currentYear, workDays: vacationWorkDays, annualEntitlement: entitlement)
        let annualForDisplay = (currentYear == startYear) ? 0 : entitlement
        vacationStats = (used: stats.used, remaining: stats.remaining, carryIn: stats.carryIn, annual: annualForDisplay)
        isCurrentYearStartYear = (currentYear == startYear)
    }

    // MARK: - Helper Methods

    private func updateCurrentPeriod() {
        let currentDate = Date()
        let calendar = Calendar.current
        selectedYear = calendar.component(.year, from: currentDate)
        selectedMonth = calendar.component(.month, from: currentDate)
        selectedWeek = currentDate
    }
}

// MARK: - Section Header (style Apple Settings)

private struct SectionHeader: View {
    let title: String
    let icon: String
    let color: Color

    var body: some View {
        HStack(spacing: DS.Spacing.sm) {
            Image(systemName: icon)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(color)
                .frame(width: DS.Spacing.xl)
                .accessibilityHidden(true)

            Text(title)
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
                .textCase(nil)
        }
        .padding(.bottom, DS.Spacing.xs)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Stats Row

private struct StatsRow: View, Equatable {
    let stats: (totalHours: Double, overtimeSeconds: Int)
    let showMissing: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static func == (lhs: StatsRow, rhs: StatsRow) -> Bool {
        lhs.stats.totalHours == rhs.stats.totalHours &&
        lhs.stats.overtimeSeconds == rhs.stats.overtimeSeconds &&
        lhs.showMissing == rhs.showMissing
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Spacing.md))
            : AnyLayout(HStackLayout())

        layout {
            VStack(alignment: .leading, spacing: 3) {
                Text("stats.workedHours".localized)
                    .font(.caption)
                    .foregroundStyle(DS.Colors.secondaryText)
                Text(WorkTimeCalculations.formattedHoursRounded(stats.totalHours))
                    .font(.system(.title2, design: .rounded))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }

            if !dynamicTypeSize.isAccessibilitySize {
                Spacer()
            }

            VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                Text(stats.overtimeSeconds >= 0
                     ? "stats.overtimeHours".localized
                     : "stats.missingHours".localized)
                    .font(.caption)
                    .foregroundStyle(DS.Colors.secondaryText)
                HStack(spacing: 4) {
                    if stats.overtimeSeconds != 0 {
                        Image(systemName: stats.overtimeSeconds > 0 ? "arrow.up" : "arrow.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(DS.Colors.balance(Double(stats.overtimeSeconds)))
                            .accessibilityHidden(true)
                    }
                    Text(WorkTimeCalculations.formattedSecondsRounded(stats.overtimeSeconds))
                        .font(.system(.title2, design: .rounded))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(DS.Colors.balance(Double(stats.overtimeSeconds)))
                        .contentTransition(.numericText(countsDown: stats.overtimeSeconds < 0))
                }
            }
        }
        .padding(.vertical, DS.Spacing.xs)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Vacation Section

private struct VacationSection: View {
    let stats: (used: Double, remaining: Double, carryIn: Double, annual: Double)
    let isStartYear: Bool

    @State private var showVacationsView = false

    /// Aucun droit annuel ni solde de départ : la barre et le solde n'ont pas de sens.
    private var isConfigured: Bool {
        stats.annual + stats.carryIn > 0
    }

    private var usageProgress: Double {
        let total = stats.annual + stats.carryIn
        return total > 0 ? min(1.0, stats.used / total) : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            SectionHeader(
                title: "navigation.vacations".localized,
                icon: "sun.max.fill",
                color: .orange
            )

            if isConfigured {
                configuredContent
            } else {
                notConfiguredContent
            }

            Divider()

            // Bouton détails
            Button {
                showVacationsView = true
            } label: {
                HStack {
                    Text("action.viewDetails".localized)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding()
        .dsContentSurface(cornerRadius: DS.Radius.card)
        .sheet(isPresented: $showVacationsView) {
            VacationsView()
        }
    }

    /// Solde non réglé : on invite à saisir les jours de congé, et on montre seulement les jours pris.
    @ViewBuilder
    private var notConfiguredContent: some View {
        Text("vacation.notConfigured".localized)
            .font(.subheadline)
            .foregroundStyle(DS.Colors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)

        Button {
            NotificationCenter.default.post(name: .openSettingsTab, object: nil)
        } label: {
            Label("vacation.setUp".localized, systemImage: "gearshape")
                .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .tint(.orange)
        .accessibilityIdentifier("vacationSetUpButton")

        if stats.used > 0 {
            Divider()
            statRow("vacation.used".localized, value: stats.used, color: .orange)
        }
    }

    @ViewBuilder
    private var configuredContent: some View {
            // Barre de progression
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                ProgressView(value: usageProgress)
                    .tint(.orange)
                    .animation(DS.Animation.progress, value: usageProgress)

                HStack {
                    Text("vacation.daysUsed".localized(stats.used))
                        .font(.caption)
                        .foregroundStyle(DS.Colors.secondaryText)
                    Spacer()
                    Text("vacation.daysOfTotal".localized(stats.used, stats.annual + stats.carryIn))
                        .font(.caption)
                        .foregroundStyle(DS.Colors.secondaryText)
                }
            }

            Divider()

            // Équivalent en heures
            HStack {
                Text("home.vacation.balanceHours".localized)
                    .font(.subheadline)
                Spacer()
                Text(formatDaysAsHours(stats.remaining))
                    .font(.system(.subheadline, design: .rounded))
                    .fontWeight(.semibold)
                    .foregroundStyle(DS.Colors.balance(stats.remaining))
            }

            // Stats détaillées
            if isStartYear {
                statRow("vacation.initialBalance".localized, value: stats.carryIn, color: .purple)
            } else {
                statRow("vacation.annualEntitlement".localized, value: stats.annual, color: .blue)
                statRow("vacation.carryIn".localized, value: stats.carryIn, color: .purple)
            }
            statRow("vacation.used".localized, value: stats.used, color: .orange)
            statRow("vacation.remaining".localized,
                    value: stats.remaining,
                    color: DS.Colors.balance(stats.remaining),
                    bold: true)
    }

    private func statRow(_ title: String, value: Double, color: Color, bold: Bool = false) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
            Spacer()
            Text("\(formatDaysValue(value))  (\(formatDaysAsHours(value)))")
                .font(.system(.subheadline, design: .rounded))
                .fontWeight(bold ? .semibold : .regular)
                .foregroundStyle(color)
        }
    }

    private func formatDaysValue(_ days: Double) -> String {
        days.decimalText(1) + " " + "time.days.short".localized
    }

    /// Convertit un nombre de jours en heures formatées (formateur partagé)
    private func formatDaysAsHours(_ days: Double) -> String {
        WorkTimeCalculations.formattedDaysAsHours(days)
    }
}

// MARK: - CardView (content layer)

struct CardView<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding()
            .dsContentSurface(cornerRadius: DS.Radius.card)
    }
}

// MARK: - Preview
#Preview {
    NavigationStack {
        HomeTabView()
            .modelContainer(for: WorkDay.self, inMemory: true)
    }
}

#if DEBUG
#Preview("Données d'exemple") {
    NavigationStack {
        HomeTabView()
            .modelContainer(try! DisplayPreviewData.makeContainer())
    }
    .transaction { transaction in
        transaction.animation = nil
        transaction.disablesAnimations = true
    }
}

#Preview("Solde négatif") {
    NavigationStack {
        HomeTabView()
            .modelContainer(try! DisplayPreviewData.makeContainer(negativeBalance: true))
    }
    .transaction { transaction in
        transaction.animation = nil
        transaction.disablesAnimations = true
    }
}
#endif
