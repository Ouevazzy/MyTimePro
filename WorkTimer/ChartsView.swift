//
//  ChartsView.swift
//  WorkTimer
//
//  Graphiques de visualisation des heures de travail.
//  Coordinateur : récupère les WorkDay, délègue le calcul à ChartsDataService
//  et le rendu aux sous-vues de ChartsSubviews.
//

import SwiftUI
import SwiftData

private struct ChartsLoadIdentity: Hashable {
    let year: Int
    let revision: Int
}

// MARK: - Charts View

struct ChartsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedYear: Int = Calendar.current.component(.year, from: Date())
    @State private var selectedChartType: ChartType = .daily
    @State private var dataRevision = 0
    @State private var animateCharts = false
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 250
    @State private var cachedWeeklyData: [WeeklyHoursData] = []
    @State private var cachedMonthlyData: [MonthlyHoursData] = []
    @State private var cachedDailyData: [DailyHoursData] = []
    @State private var cachedDistributionData: [WorkTypeDistribution] = []
    @State private var cachedSummary: ChartSummary = .empty
    @State private var availableYears: [Int] = [Calendar.current.component(.year, from: Date())]

    enum ChartType: String, CaseIterable, Hashable {
        case daily
        case weekly
        case monthly
        case distribution

        var title: String {
            switch self {
            case .daily: return "charts.type.daily".localized
            case .weekly: return "charts.type.weekly".localized
            case .monthly: return "charts.type.monthly".localized
            case .distribution: return "charts.type.distribution".localized
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // Sélecteur d'année et type
                headerSection

                // Graphique principal
                switch selectedChartType {
                case .weekly:
                    WeeklyChartView(
                        data: cachedWeeklyData,
                        chartHeight: chartHeight,
                        animate: animateCharts,
                        reduceMotion: reduceMotion
                    )
                case .monthly:
                    MonthlyChartView(
                        data: cachedMonthlyData,
                        selectedYear: selectedYear,
                        chartHeight: chartHeight,
                        animate: animateCharts,
                        reduceMotion: reduceMotion
                    )
                case .daily:
                    DailyChartView(
                        data: cachedDailyData,
                        chartHeight: chartHeight,
                        animate: animateCharts,
                        reduceMotion: reduceMotion
                    )
                case .distribution:
                    DistributionChartView(
                        data: cachedDistributionData,
                        chartHeight: chartHeight,
                        animate: animateCharts,
                        reduceMotion: reduceMotion
                    )
                }

                // Résumé statistique
                ChartsSummaryView(summary: cachedSummary, selectedYear: selectedYear)
            }
            .padding()
            // iPad : colonne de lecture centrée, la zone de défilement reste pleine largeur.
            .dsReadableWidth()
        }
        .dsScreenBackground(.teal)
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .refreshable {
            dataRevision += 1
        }
        .navigationTitle("charts.title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: selectedChartType)
        .task(id: ChartsLoadIdentity(year: selectedYear, revision: dataRevision)) {
            loadChartData()
        }
        // Liste des années : à l'ouverture et quand les données changent, pas à chaque
        // changement d'année (deux lectures d'une seule journée, voir loadAvailableYears).
        .task(id: dataRevision) {
            loadAvailableYears()
        }
        // Journées enregistrées ici ou reçues d'iCloud : relecture (lecture seule).
        .onReceive(NotificationCenter.default.publisher(for: .workDaysDidChange)) { _ in
            dataRevision += 1
        }
        .onChange(of: selectedChartType) { _, _ in
            restartChartAnimation()
        }
    }

    // MARK: - Header Section

    private var headerSection: some View {
        VStack(spacing: 12) {
            // Sélecteur de type de graphique
            Picker("charts.type.label".localized, selection: $selectedChartType) {
                ForEach(ChartType.allCases, id: \.self) { type in
                    Text(type.title).tag(type)
                }
            }
            .pickerStyle(.segmented)

            // Sélecteur d'année commun (précédent / année / suivant), limité aux
            // années proposées : de la première à la dernière journée saisie.
            PeriodNavigator(
                title: String(selectedYear),
                previousLabel: "accessibility.previousYear".localized,
                nextLabel: "accessibility.nextYear".localized,
                titleAccessibilityLabel: "\("charts.year".localized) \(selectedYear)",
                canGoPrevious: previousAvailableYear != nil,
                canGoNext: nextAvailableYear != nil,
                onPrevious: { if let year = previousAvailableYear { selectedYear = year } },
                onNext: { if let year = nextAvailableYear { selectedYear = year } }
            )
        }
        .padding(DS.Spacing.md)
        .dsContentSurface(cornerRadius: DS.Radius.card)
    }

    /// Année proposée juste avant l'année affichée (liste triée du plus récent au plus ancien).
    private var previousAvailableYear: Int? {
        availableYears.filter { $0 < selectedYear }.max()
    }

    /// Année proposée juste après l'année affichée.
    private var nextAvailableYear: Int? {
        availableYears.filter { $0 > selectedYear }.min()
    }

    // MARK: - Data Loading

    private func loadChartData() {
        let calendar = Calendar.current

        guard let yearStart = calendar.date(from: DateComponents(year: selectedYear)),
              let yearEnd = calendar.date(byAdding: .year, value: 1, to: yearStart),
              let dailyRange = ChartsDateRange.last30Days(
                in: selectedYear,
                relativeTo: Date(),
                calendar: calendar
              ) else { return }

        let yearWorkDays = fetchWorkDays(from: yearStart, to: yearEnd, order: .forward)
        let dailyWorkDays = fetchWorkDays(from: dailyRange.start, to: dailyRange.end, order: .forward)

        cachedWeeklyData = ChartsDataService.weeklyData(from: yearWorkDays)
        cachedMonthlyData = ChartsDataService.monthlyData(from: yearWorkDays)
        cachedDailyData = ChartsDataService.dailyData(from: dailyWorkDays)
        cachedDistributionData = ChartsDataService.distributionData(from: yearWorkDays)
        cachedSummary = ChartsDataService.summary(from: yearWorkDays)
        restartChartAnimation()
    }

    /// Années proposées : de la première à la dernière journée saisie, plus l'année
    /// affichée. Deux lectures limitées à une journée (la plus ancienne, la plus
    /// récente) au lieu de relire tout l'historique.
    private func loadAvailableYears() {
        let calendar = Calendar.current
        var years: Set<Int> = [selectedYear]
        if let first = fetchBoundaryDate(order: .forward),
           let last = fetchBoundaryDate(order: .reverse) {
            let firstYear = calendar.component(.year, from: first)
            let lastYear = max(firstYear, calendar.component(.year, from: last))
            years.formUnion(firstYear...lastYear)
        }
        availableYears = years.sorted(by: >)
    }

    /// Date de la journée la plus ancienne (`.forward`) ou la plus récente (`.reverse`).
    private func fetchBoundaryDate(order: SortOrder) -> Date? {
        var descriptor = FetchDescriptor<WorkDay>(
            predicate: #Predicate<WorkDay> { !$0.isDeleted },
            sortBy: [SortDescriptor(\.date, order: order)]
        )
        descriptor.fetchLimit = 1
        descriptor.propertiesToFetch = [\.date, \.isDeleted]

        do {
            return try modelContext.fetch(descriptor).first?.date
        } catch {
            AppLogger.error("Chart years fetch failed", category: AppLogger.data, error: error)
            return nil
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
            AppLogger.error("Chart work days fetch failed", category: AppLogger.data, error: error)
            return []
        }
    }

    private func restartChartAnimation() {
        guard !reduceMotion else {
            animateCharts = true
            return
        }

        animateCharts = false
        DispatchQueue.main.async {
            withAnimation(DS.Animation.appear) {
                animateCharts = true
            }
        }
    }
}

enum ChartsDateRange {
    /// Retourne une fenêtre de 30 jours entièrement contenue dans l'année choisie.
    /// Pour l'année courante elle se termine demain afin d'inclure aujourd'hui ;
    /// pour une année passée elle se termine au premier janvier suivant.
    static func last30Days(
        in year: Int,
        relativeTo now: Date,
        calendar: Calendar
    ) -> DateInterval? {
        guard let yearStart = calendar.date(from: DateComponents(year: year)),
              let yearEnd = calendar.date(byAdding: .year, value: 1, to: yearStart) else {
            return nil
        }

        let currentYear = calendar.component(.year, from: now)
        let end: Date
        if year == currentYear {
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else {
                return nil
            }
            end = min(tomorrow, yearEnd)
        } else {
            end = yearEnd
        }

        guard let candidateStart = calendar.date(byAdding: .day, value: -30, to: end) else {
            return nil
        }
        return DateInterval(start: max(yearStart, candidateStart), end: end)
    }
}

// MARK: - WorkDayType Extension

extension WorkDayType {
    var displayName: String {
        localizedName
    }
}

#Preview {
    NavigationStack {
        ChartsView()
            .modelContainer(for: WorkDay.self, inMemory: true)
    }
}
