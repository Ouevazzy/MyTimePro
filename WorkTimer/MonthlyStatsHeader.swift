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
        HStack(spacing: DS.Spacing.md) {
            Label {
                Text(WorkTimeCalculations.formattedHoursTruncated(stats.totalHours))
                    .font(.system(.subheadline, design: .rounded))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            } icon: {
                Image(systemName: "clock.fill")
                    .foregroundStyle(.blue)
            }

            Divider()
                .frame(height: 16)

            Label {
                Text(WorkTimeCalculations.formattedSecondsTruncated(stats.overtimeSeconds))
                    .font(.system(.subheadline, design: .rounded))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(stats.overtimeSeconds >= 0 ? DS.Colors.positive : DS.Colors.negative)
                    .contentTransition(.numericText(countsDown: stats.overtimeSeconds < 0))
            } icon: {
                Image(systemName: stats.overtimeSeconds >= 0 ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                    .foregroundStyle(stats.overtimeSeconds >= 0 ? DS.Colors.positive : DS.Colors.negative)
            }

            if stats.totalBonus > 0 {
                Divider()
                    .frame(height: 16)
                Label {
                    Text((stats.totalBonus).decimalText(0))
                        .font(.system(.subheadline, design: .rounded))
                        .fontWeight(.semibold)
                        .foregroundStyle(.orange)
                        .contentTransition(.numericText())
                } icon: {
                    Image(systemName: "dollarsign.circle.fill")
                        .foregroundStyle(.orange)
                }
            }

            Spacer()
        }
        .padding(.horizontal, DS.Spacing.lg)
        .padding(.vertical, DS.Spacing.sm)
        .background(Color(.systemGroupedBackground))
    }
}
