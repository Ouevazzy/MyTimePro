//
//  WeekSectionHeader.swift
//  WorkTimer
//
//  En-tête de section de la liste des journées (une semaine).
//

import SwiftUI

/// En-tête d'une semaine : numéro, dates, total des heures et solde.
struct WeekSectionHeader: View {
    let weekStart: Date
    let totalHours: Double
    let overtimeSeconds: Int
    /// Ajoute l'année aux dates : utile quand la liste couvre tout l'historique.
    var showsYear: Bool = false
    var isEditMode: Bool = false
    var isSelected: Bool = false
    var onToggleSelection: (() -> Void)? = nil

    /// Numéro ISO, identique à celui du calendrier et de la feuille d'heures.
    private var weekNumber: Int {
        Calendar.workWeek.component(.weekOfYear, from: weekStart)
    }

    private var rangeText: String {
        let end = Calendar.workWeek.date(byAdding: .day, value: 6, to: weekStart) ?? weekStart
        let endText = showsYear
            ? end.formatted(.dateTime.day().month(.abbreviated).year())
            : end.formatted(.dateTime.day().month(.abbreviated))
        return "\(weekStart.formatted(.dateTime.day().month(.abbreviated))) – \(endText)"
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.sm) {
            if isEditMode {
                Button {
                    onToggleSelection?()
                } label: {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? .blue : .gray)
                        .font(.title3)
                }
                .transition(.scale.combined(with: .opacity))
            }

            VStack(alignment: .leading, spacing: 0) {
                Text("workDays.week.title".localized(weekNumber))
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                Text(rangeText)
                    .font(.caption)
                    .foregroundStyle(DS.Colors.secondaryText)
            }

            Spacer()

            Text(WorkTimeCalculations.formattedHoursTruncated(totalHours))
                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Color.primary)

            if overtimeSeconds != 0 {
                let signedBalance = WorkTimeCalculations.formattedSignedSecondsRounded(overtimeSeconds)
                Text(signedBalance)
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(overtimeSeconds > 0 ? DS.Colors.positive : DS.Colors.negative)
                    // VoiceOver : libellé selon le signe, puis le solde signé.
                    .accessibilityLabel(overtimeSeconds > 0 ? "stats.overtimeHours".localized : "stats.missingHours".localized)
                    .accessibilityValue(WorkTimeCalculations.spokenSeconds(overtimeSeconds))
            }
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
    }
}
