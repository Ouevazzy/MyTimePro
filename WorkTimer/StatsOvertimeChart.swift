import SwiftUI
import Charts

/// Histogramme du solde d'heures par mois, en tête de Statistiques.
/// Vert au-dessus de zéro, rouge en dessous : on voit d'un coup d'œil les mois chargés.
struct StatsOvertimeChart: View, Equatable {
    struct Point: Identifiable, Equatable {
        let month: Int
        let monthStart: Date
        let overtimeHours: Double
        let label: String
        var id: Int { month }
    }

    let points: [Point]
    var onShowAllCharts: (() -> Void)?

    static func == (lhs: StatsOvertimeChart, rhs: StatsOvertimeChart) -> Bool {
        lhs.points == rhs.points
    }

    /// Du premier mois saisi jusqu'au mois en cours (ou décembre pour une année passée).
    static func points(year: Int, months: [MonthStats], calendar: Calendar = .current, now: Date = Date()) -> [Point] {
        let currentYear = calendar.component(.year, from: now)
        let active = months.filter(\.hasActivity)
        guard year <= currentYear, let firstMonth = active.map(\.month).min() else { return [] }
        let lastMonth = max(firstMonth, year == currentYear ? calendar.component(.month, from: now) : 12)
        let byMonth = Dictionary(months.map { ($0.month, $0) }, uniquingKeysWith: { first, _ in first })
        return (firstMonth...lastMonth).compactMap { month in
            guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else { return nil }
            let seconds = byMonth[month]?.overtimeSeconds ?? 0
            return Point(
                month: month,
                monthStart: start,
                overtimeHours: Double(seconds) / 3600,
                label: WorkTimeCalculations.formattedSecondsRounded(seconds)
            )
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            HStack {
                Label("stats.chart.overtimeTitle".localized, systemImage: "chart.bar.fill")
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                Spacer()
                if let onShowAllCharts {
                    Button("stats.chart.allCharts".localized, action: onShowAllCharts)
                        .font(.subheadline)
                        .accessibilityIdentifier("stats.allCharts")
                }
            }

            Chart(points) { point in
                BarMark(
                    x: .value("charts.axis.month".localized, point.monthStart, unit: .month),
                    y: .value("stats.overtimeHours".localized, point.overtimeHours)
                )
                .foregroundStyle(point.overtimeHours >= 0 ? DS.Colors.positive : DS.Colors.negative)
                .cornerRadius(3)
                .accessibilityLabel(point.monthStart.formatted(.dateTime.month(.wide)))
                .accessibilityValue(point.label)

                RuleMark(y: .value("", 0))
                    .foregroundStyle(Color.secondary.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let hours = value.as(Double.self) {
                            Text(hours.formatted(.number.precision(.fractionLength(0))) + "time.hours.short".localized)
                        }
                    }
                }
            }
            .frame(height: 160)
            .accessibilityIdentifier("stats.overtimeChart")
        }
        .padding(DS.Spacing.lg)
        .dsContentSurface()
    }
}
