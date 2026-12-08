//
//  MonthlyStatsHeader.swift
//  WorkTimer
//
//  Totaux du mois affichés en tête de la liste des journées.
//

import SwiftUI

struct MonthlyStatsHeader: View {
    let stats: (totalHours: Double, overtimeSeconds: Int, totalBonus: Double)
    var body: some View {
        // Sur une ligne si elle tient ; sinon en colonne (grandes tailles de texte),
        // plutôt que de couper « 0h00 » en « 0h0 » puis « 0 ».
        HStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Spacing.md) { items(stacked: false) }
                VStack(alignment: .leading, spacing: DS.Spacing.xs) { items(stacked: true) }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.Spacing.lg)
        .padding(.vertical, DS.Spacing.sm)
        .background(Color(.systemGroupedBackground))
    }

    @ViewBuilder
    private func items(stacked: Bool) -> some View {
        Label {
            Text(WorkTimeCalculations.formattedHoursTruncated(stats.totalHours))
                .font(.system(.subheadline, design: .rounded))
                .fontWeight(.semibold)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
        } icon: {
            Image(systemName: "clock.fill")
                .foregroundStyle(.blue)
        }

        if !stacked {
            Divider()
                .frame(height: 16)
        }

        Label {
            Text(WorkTimeCalculations.formattedSecondsTruncated(stats.overtimeSeconds))
                .font(.system(.subheadline, design: .rounded))
                .fontWeight(.semibold)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(stats.overtimeSeconds >= 0 ? DS.Colors.positive : DS.Colors.negative)
                .contentTransition(.numericText(countsDown: stats.overtimeSeconds < 0))
        } icon: {
            Image(systemName: stats.overtimeSeconds >= 0 ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                .foregroundStyle(stats.overtimeSeconds >= 0 ? DS.Colors.positive : DS.Colors.negative)
        }

        if stats.totalBonus > 0 {
            if !stacked {
                Divider()
                    .frame(height: 16)
            }
            Label {
                Text((stats.totalBonus).decimalText(0))
                    .font(.system(.subheadline, design: .rounded))
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .foregroundStyle(.orange)
                    .contentTransition(.numericText())
            } icon: {
                Image(systemName: "dollarsign.circle.fill")
                    .foregroundStyle(.orange)
            }
        }
    }
}
