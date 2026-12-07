//
//  ChartsSubviews.swift
//  WorkTimer
//
//  Sous-vues de graphiques extraites de ChartsView pour alléger le coordinateur.
//  Chaque vue reçoit ses données déjà calculées par ChartsDataService.
//

import SwiftUI
import Charts
import Accessibility

// MARK: - Shared Palette

enum ChartPalette {
    /// Couleur de référence d'un type d'activité (légendes et pastilles de détail).
    /// Reprend `WorkDayType.color` : une seule palette dans toute l'app.
    static func color(for type: WorkDayType) -> Color {
        type.color
    }
}

// MARK: - Accessibilité des graphiques

/// Libellés VoiceOver partagés par les graphiques de solde (graphique mensuel et
/// histogramme des statistiques). Le signe du solde est dit en toutes lettres :
/// il n'est jamais porté par la seule couleur.
enum ChartAccessibility {
    /// « Surplus de 4 heures et 30 minutes », « Déficit de 2 heures », « Solde à l'équilibre ».
    static func balancePhrase(hours: Double) -> String {
        let minutes = HoursFormatter.roundedMinutes(hours: hours)
        guard minutes != 0 else { return "charts.accessibility.balanced".localized }
        let magnitude = HoursFormatter.spokenText(totalMinutes: abs(minutes))
        return (minutes > 0 ? "charts.accessibility.surplus" : "charts.accessibility.deficit").localized(magnitude)
    }

    /// Valeur d'un mois : heures travaillées puis solde signé.
    static func monthValue(totalHours: Double, balanceHours: Double) -> String {
        "charts.accessibility.monthValue".localized(
            WorkTimeCalculations.spokenHours(totalHours),
            balancePhrase(hours: balanceHours)
        )
    }

    /// Résumé du graphique : solde cumulé sur les mois affichés.
    static func periodSummary(balanceHours: Double) -> String {
        "charts.accessibility.periodBalance".localized(balancePhrase(hours: balanceHours))
    }

    /// Axe des heures, englobant toujours zéro (les soldes peuvent être négatifs).
    static func hoursRange(_ values: [Double]) -> ClosedRange<Double> {
        min(values.min() ?? 0, 0)...max(values.max() ?? 0, 0)
    }
}

/// Description audio du graphique mensuel (Graphiques audio de VoiceOver) :
/// une série pour les heures travaillées, une pour le solde signé.
struct MonthlyChartDescriptor: AXChartDescriptorRepresentable {
    let data: [MonthlyHoursData]
    let selectedYear: Int

    func makeChartDescriptor() -> AXChartDescriptor {
        let xAxis = AXCategoricalDataAxisDescriptor(
            title: "charts.axis.month".localized,
            categoryOrder: data.map(\.monthName)
        )
        let yAxis = AXNumericDataAxisDescriptor(
            title: "charts.axis.hours".localized,
            range: ChartAccessibility.hoursRange(data.flatMap { [$0.totalHours, $0.overtime] }),
            gridlinePositions: []
        ) { value in
            WorkTimeCalculations.spokenHours(value)
        }
        let totalSeries = AXDataSeriesDescriptor(
            name: "charts.legend.total".localized,
            isContinuous: false,
            dataPoints: data.map {
                AXDataPoint(x: $0.monthName, y: $0.totalHours, label: WorkTimeCalculations.spokenHours($0.totalHours))
            }
        )
        let balanceSeries = AXDataSeriesDescriptor(
            name: "charts.accessibility.balanceSeries".localized,
            isContinuous: false,
            dataPoints: data.map {
                AXDataPoint(x: $0.monthName, y: $0.overtime, label: ChartAccessibility.balancePhrase(hours: $0.overtime))
            }
        )
        return AXChartDescriptor(
            title: "charts.accessibility.monthly".localized(String(selectedYear)),
            summary: ChartAccessibility.periodSummary(balanceHours: data.reduce(0) { $0 + $1.overtime }),
            xAxis: xAxis,
            yAxis: yAxis,
            additionalAxes: [],
            series: [totalSeries, balanceSeries]
        )
    }
}

// MARK: - Axe des heures et sélection

enum ChartHoursAxis {
    /// Axe vertical des heures avec unité (« 8h »), comme l'histogramme des statistiques.
    static func hoursMarks() -> some AxisContent {
        AxisMarks(position: .leading) { value in
            AxisGridLine()
            AxisTick()
            AxisValueLabel {
                if let hours = value.as(Double.self) {
                    Text(hours.formatted(.number.precision(.fractionLength(0...1))) + "time.hours.short".localized)
                }
            }
        }
    }

    /// Placement de l'étiquette de sélection : toujours dans les limites du graphique.
    static var selectionOverflow: AnnotationOverflowResolution {
        AnnotationOverflowResolution(x: .fit(to: .chart), y: .fit(to: .chart))
    }
}

/// Valeur de la barre touchée (`chartXSelection`), affichée en haut du graphique.
/// Ignorée par VoiceOver : chaque barre porte déjà son libellé et sa valeur.
struct ChartSelectionLabel: View {
    let title: String
    let value: String
    var detail: String? = nil
    var detailColor: Color = .secondary

    var body: some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
            if let detail {
                Text(detail)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(detailColor)
            }
        }
        .padding(.horizontal, DS.Spacing.sm)
        .padding(.vertical, DS.Spacing.xs)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DS.Radius.small))
        .accessibilityHidden(true)
    }
}

// MARK: - Empty State

struct EmptyChartView: View {
    var body: some View {
        ContentUnavailableView {
            Label("charts.noData".localized, systemImage: "chart.bar.xaxis")
        } description: {
            Text("charts.noDataHelp".localized)
        }
        .symbolRenderingMode(.hierarchical)
        .tint(.secondary)
        .frame(height: 200)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Weekly Chart

struct WeeklyChartView: View {
    let data: [WeeklyHoursData]
    let chartHeight: CGFloat
    let animate: Bool
    let reduceMotion: Bool

    /// Semaine touchée : sa valeur s'affiche en haut du graphique.
    @State private var selectedWeek: String?

    /// Horaires prévus distincts : une seule ligne pleine largeur d'ordinaire ;
    /// plusieurs niveaux (changement de contrat) donnent un palier par semaine.
    private var expectedLevels: [Double] {
        Array(Set(data.map(\.standardHours))).sorted()
    }

    private var selectedItems: [WeeklyHoursData] {
        guard let selectedWeek, let item = data.first(where: { $0.weekLabel == selectedWeek }) else { return [] }
        return [item]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("charts.weeklyHours".localized)
                .font(.headline)

            if data.isEmpty {
                EmptyChartView()
            } else {
                Chart {
                    ForEach(data) { item in
                        BarMark(
                            x: .value("charts.axis.week".localized, item.weekLabel),
                            y: .value("charts.axis.hours".localized, animate ? item.totalHours : 0)
                        )
                        .foregroundStyle(
                            LinearGradient(colors: [.blue, .cyan], startPoint: .bottom, endPoint: .top)
                        )
                        .cornerRadius(4)
                        .accessibilityLabel(item.weekLabel)
                        .accessibilityValue(WorkTimeCalculations.spokenHours(item.totalHours))
                    }

                    // Ligne de référence pour l'horaire prévu (légende sous le graphique).
                    if expectedLevels.count > 1 {
                        // Horaire changé en cours de période (historique de contrat) :
                        // un palier par semaine, pour savoir quel objectif vaut pour quelle barre.
                        ForEach(data) { item in
                            LineMark(
                                x: .value("charts.axis.week".localized, item.weekLabel),
                                y: .value("charts.legend.expected".localized, item.standardHours)
                            )
                            .interpolationMethod(.stepCenter)
                            .foregroundStyle(.orange.opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 5]))
                            .accessibilityHidden(true)
                        }
                    } else {
                        ForEach(expectedLevels, id: \.self) { hours in
                            RuleMark(y: .value("charts.legend.expected".localized, hours))
                                .foregroundStyle(.orange.opacity(0.5))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 5]))
                                .accessibilityHidden(true)
                        }
                    }

                    // Semaine touchée : heures et solde signé.
                    ForEach(selectedItems) { item in
                        RuleMark(x: .value("charts.axis.week".localized, item.weekLabel))
                            .foregroundStyle(Color.secondary.opacity(0.3))
                            .accessibilityHidden(true)
                            .annotation(position: .top, spacing: 0, overflowResolution: ChartHoursAxis.selectionOverflow) {
                                ChartSelectionLabel(
                                    title: item.weekLabel,
                                    value: WorkTimeCalculations.formattedHoursRounded(item.totalHours),
                                    detail: WorkTimeCalculations.hoursFormatter().string(hours: item.overtime, signed: true),
                                    detailColor: DS.Colors.balance(item.overtime)
                                )
                            }
                    }
                }
                .chartXSelection(value: $selectedWeek)
                .chartYAxis {
                    ChartHoursAxis.hoursMarks()
                }
                .chartXAxis {
                    AxisMarks { _ in
                        AxisValueLabel()
                            .font(.caption2)
                    }
                }
                .frame(height: chartHeight)
                .accessibilityLabel("charts.accessibility.weekly".localized(data.count))
                .animation(reduceMotion ? nil : DS.Animation.progress, value: animate)

                // Légende de la ligne pointillée.
                HStack(spacing: 6) {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 1))
                        path.addLine(to: CGPoint(x: 22, y: 1))
                    }
                    .stroke(Color.orange.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5]))
                    .frame(width: 22, height: 2)
                    .accessibilityHidden(true)
                    Text("charts.legend.expected".localized)
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
            }
        }
        .padding()
        .dsContentSurface(cornerRadius: DS.Radius.card)
    }
}

// MARK: - Monthly Chart

struct MonthlyChartView: View {
    let data: [MonthlyHoursData]
    let selectedYear: Int
    let chartHeight: CGFloat
    let animate: Bool
    let reduceMotion: Bool

    /// Mois touché : son total et son solde s'affichent en haut du graphique.
    @State private var selectedMonth: String?

    private var selectedItems: [MonthlyHoursData] {
        guard let selectedMonth, let item = data.first(where: { $0.monthName == selectedMonth }) else { return [] }
        return [item]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("charts.monthlyHours".localized)
                .font(.headline)

            if data.isEmpty {
                EmptyChartView()
            } else {
                Chart {
                    ForEach(data) { item in
                        BarMark(
                            x: .value("charts.axis.month".localized, item.monthName),
                            y: .value("charts.axis.hours".localized, animate ? item.totalHours : 0)
                        )
                        .foregroundStyle(
                            LinearGradient(colors: [.purple, .pink], startPoint: .bottom, endPoint: .top)
                        )
                        .cornerRadius(4)
                        .position(by: .value("series", "total"))
                        // Signe du solde au-dessus de la barre : lisible sans distinguer le vert du rouge.
                        .annotation(position: .top, spacing: 2) {
                            balanceSign(for: item.overtime)
                        }
                        // VoiceOver lit les heures travaillées et le solde signé du mois.
                        .accessibilityLabel(item.monthName)
                        .accessibilityValue(ChartAccessibility.monthValue(totalHours: item.totalHours, balanceHours: item.overtime))

                        // Solde du mois à côté du total, signé : un surplus monte, un déficit
                        // descend sous zéro. Superposé au total, un déficit plus grand que les
                        // heures travaillées faisait croire à des heures en plus.
                        // BarMark toujours émis (hauteur nulle si overtime == 0) pour éviter
                        // un _ConditionalContent dont la conformité à ChartContent exige iOS 27+.
                        BarMark(
                            x: .value("charts.axis.month".localized, item.monthName),
                            y: .value("charts.axis.overtime".localized, animate ? item.overtime : 0)
                        )
                        .position(by: .value("series", "balance"))
                        .foregroundStyle(item.overtime >= 0 ? DS.Colors.positive : DS.Colors.negative)
                        .cornerRadius(4)
                        .accessibilityHidden(true)
                    }

                    // Mois touché : total et solde signé.
                    ForEach(selectedItems) { item in
                        RuleMark(x: .value("charts.axis.month".localized, item.monthName))
                            .foregroundStyle(Color.secondary.opacity(0.3))
                            .accessibilityHidden(true)
                            .annotation(position: .top, spacing: 0, overflowResolution: ChartHoursAxis.selectionOverflow) {
                                ChartSelectionLabel(
                                    title: item.monthName,
                                    value: WorkTimeCalculations.formattedHoursRounded(item.totalHours),
                                    detail: WorkTimeCalculations.hoursFormatter().string(hours: item.overtime, signed: true),
                                    detailColor: DS.Colors.balance(item.overtime)
                                )
                            }
                    }
                }
                .chartXSelection(value: $selectedMonth)
                .chartYAxis {
                    ChartHoursAxis.hoursMarks()
                }
                .frame(height: chartHeight)
                .accessibilityLabel("charts.accessibility.monthly".localized(String(selectedYear)))
                .accessibilityChartDescriptor(MonthlyChartDescriptor(data: data, selectedYear: selectedYear))
                .animation(reduceMotion ? nil : DS.Animation.progress, value: animate)

                // Légende : signe + / − en plus de la couleur.
                HStack(spacing: 20) {
                    legendItem(color: .purple, symbol: "circle.fill", text: "charts.legend.total".localized)
                    legendItem(color: DS.Colors.positive, symbol: "plus.circle.fill", text: "charts.legend.surplus".localized)
                    legendItem(color: DS.Colors.negative, symbol: "minus.circle.fill", text: "charts.legend.deficit".localized)
                }
                .font(.caption)
            }
        }
        .padding()
        .dsContentSurface(cornerRadius: DS.Radius.card)
    }

    private func legendItem(color: Color, symbol: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .imageScale(.small)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(.secondary)
        }
    }

    /// « + » pour un surplus, « − » pour un déficit, rien si le solde arrondi est nul.
    @ViewBuilder
    private func balanceSign(for overtime: Double) -> some View {
        let minutes = HoursFormatter.roundedMinutes(hours: overtime)
        if minutes != 0 {
            Image(systemName: minutes > 0 ? "plus" : "minus")
                .font(.caption2.weight(.bold))
                .foregroundStyle(minutes > 0 ? DS.Colors.positive : DS.Colors.negative)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Daily Chart (Last 30 days)

struct DailyChartView: View {
    let data: [DailyHoursData]
    let chartHeight: CGFloat
    let animate: Bool
    let reduceMotion: Bool

    /// Jour touché : ses heures s'affichent en haut du graphique.
    @State private var selectedDate: Date?

    private var selectedItems: [DailyHoursData] {
        guard let selectedDate,
              let item = data.first(where: { Calendar.current.isDate($0.date, inSameDayAs: selectedDate) }) else { return [] }
        return [item]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("charts.last30Days".localized)
                .font(.headline)

            if data.isEmpty {
                EmptyChartView()
            } else {
                Chart {
                    ForEach(data) { item in
                        BarMark(
                            x: .value("charts.axis.day".localized, item.date, unit: .day),
                            y: .value("charts.axis.hours".localized, animate ? item.hours : 0)
                        )
                        .foregroundStyle(by: .value("workDay.type".localized, item.type.displayName))
                        .cornerRadius(2)
                        .accessibilityLabel(item.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .accessibilityValue("\(item.type.displayName), \(WorkTimeCalculations.spokenHours(item.hours))")
                    }

                    // Jour touché : heures et type.
                    ForEach(selectedItems) { item in
                        RuleMark(x: .value("charts.axis.day".localized, item.date, unit: .day))
                            .foregroundStyle(Color.secondary.opacity(0.3))
                            .accessibilityHidden(true)
                            .annotation(position: .top, spacing: 0, overflowResolution: ChartHoursAxis.selectionOverflow) {
                                ChartSelectionLabel(
                                    title: item.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)),
                                    value: WorkTimeCalculations.formattedHoursRounded(item.hours),
                                    detail: item.type.displayName
                                )
                            }
                    }
                }
                .chartXSelection(value: $selectedDate)
                .chartYAxis {
                    ChartHoursAxis.hoursMarks()
                }
                .chartForegroundStyleScale(
                    domain: WorkDayType.allCases.map(\.displayName),
                    range: WorkDayType.allCases.map { ChartPalette.color(for: $0) }
                )
                .chartLegend(.hidden)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                            .font(.caption2)
                    }
                }
                .frame(height: chartHeight)
                .accessibilityLabel("charts.accessibility.daily".localized(data.count))
                .animation(reduceMotion ? nil : DS.Animation.progress, value: animate)

                typeLegend(for: ChartsDataService.orderedTypes(in: data))
            }
        }
        .padding()
        .dsContentSurface(cornerRadius: DS.Radius.card)
    }

    private func typeLegend(for types: [WorkDayType]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
            ForEach(types, id: \.self) { type in
                HStack(spacing: 6) {
                    Circle()
                        .fill(ChartPalette.color(for: type))
                        .frame(width: 8, height: 8)
                    Text(type.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.top, 8)
    }
}

// MARK: - Distribution Chart

struct DistributionChartView: View {
    let data: [WorkTypeDistribution]
    let chartHeight: CGFloat
    let animate: Bool
    let reduceMotion: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("charts.distribution".localized)
                .font(.headline)

            if data.isEmpty {
                EmptyChartView()
            } else {
                Chart(data) { item in
                    SectorMark(
                        angle: .value("charts.axis.count".localized, animate ? item.count : 0),
                        innerRadius: .ratio(0.5),
                        angularInset: 2
                    )
                    .foregroundStyle(by: .value("workDay.type".localized, item.type.displayName))
                    .cornerRadius(4)
                    .accessibilityLabel(item.type.displayName)
                    .accessibilityValue("\(item.count)")
                }
                .chartForegroundStyleScale(
                    domain: WorkDayType.allCases.map(\.displayName),
                    range: WorkDayType.allCases.map { ChartPalette.color(for: $0) }
                )
                .chartLegend(.hidden)
                .frame(height: chartHeight)
                .accessibilityLabel("charts.accessibility.distribution".localized)
                .animation(reduceMotion ? nil : DS.Animation.progress, value: animate)

                // Détails
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(data) { item in
                        HStack {
                            Circle()
                                .fill(ChartPalette.color(for: item.type))
                                .frame(width: 10, height: 10)
                            Text(item.type.displayName)
                                .font(.caption)
                            Spacer()
                            Text("\(item.count)")
                                .font(.caption)
                                .fontWeight(.semibold)
                        }
                    }
                }
                .padding(.top, 8)
            }
        }
        .padding()
        .dsContentSurface(cornerRadius: DS.Radius.card)
    }
}

// MARK: - Summary

struct ChartsSummaryView: View {
    let summary: ChartSummary
    let selectedYear: Int

    var body: some View {
        VStack(spacing: 16) {
            Text(String(format: "charts.summary".localized, selectedYear))
                .font(.headline)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                summaryCard(
                    title: "stats.totalHours".localized,
                    value: WorkTimeCalculations.formattedHoursRounded(summary.totalHours),
                    spokenValue: WorkTimeCalculations.spokenHours(summary.totalHours),
                    icon: "clock.fill",
                    color: .blue
                )

                summaryCard(
                    title: "stats.overtimeHours".localized,
                    value: WorkTimeCalculations.formattedSignedSecondsRounded(summary.overtimeSeconds),
                    spokenValue: WorkTimeCalculations.spokenSeconds(summary.overtimeSeconds),
                    icon: summary.overtimeSeconds >= 0 ? "arrow.up.circle.fill" : "arrow.down.circle.fill",
                    color: DS.Colors.balance(Double(summary.overtimeSeconds))
                )

                summaryCard(
                    title: "stats.workDays".localized,
                    value: "\(summary.workDaysCount)",
                    icon: "calendar.badge.checkmark",
                    color: .purple
                )

                summaryCard(
                    title: "charts.averagePerDay".localized,
                    value: WorkTimeCalculations.formattedHoursRounded(summary.averageHours),
                    spokenValue: WorkTimeCalculations.spokenHours(summary.averageHours),
                    icon: "chart.line.uptrend.xyaxis",
                    color: .orange
                )
            }
        }
        .padding()
        .dsContentSurface(cornerRadius: DS.Radius.card)
    }

    /// `spokenValue` : version longue lue par VoiceOver (« 8 heures et 30 minutes »).
    private func summaryCard(title: String, value: String, spokenValue: String? = nil, icon: String, color: Color) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)

            Text(value)
                .font(.title3)
                .fontWeight(.bold)

            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(spokenValue ?? value)")
    }
}
