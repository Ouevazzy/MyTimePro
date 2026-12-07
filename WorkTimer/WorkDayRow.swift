//
//  WorkDayRow.swift
//  WorkTimer
//
//  Ligne d'une journée dans la liste des journées.
//

import SwiftUI

struct WorkDayRow: View, Equatable {
    let workDay: WorkDay
    var showsOvertime: Bool = true
    var isSelected: Bool = false
    var isEditMode: Bool = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Largeur de la colonne jour/numéro : suit la taille du texte (40 pt par défaut).
    @ScaledMetric(relativeTo: .title3) private var dayColumnWidth: CGFloat = 40

    // Comparaison basée sur les valeurs affichées — SwiftUI skip le re-render si rien n'a changé
    static func == (lhs: WorkDayRow, rhs: WorkDayRow) -> Bool {
        lhs.workDay.id == rhs.workDay.id &&
        lhs.workDay.modifiedAt == rhs.workDay.modifiedAt &&
        lhs.showsOvertime == rhs.showsOvertime &&
        lhs.isSelected == rhs.isSelected &&
        lhs.isEditMode == rhs.isEditMode
    }

    private var isToday: Bool {
        Calendar.current.isDateInToday(workDay.date)
    }

    /// « 7:15 – 16:30 · Pause 1h00 · note » : ce qu'on vérifie d'un coup d'œil.
    private var detailText: String? {
        var parts: [String] = []
        if let start = workDay.startTime, let end = workDay.endTime {
            parts.append("\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))")
            if workDay.type == .work && workDay.breakDuration > 0 {
                parts.append("timer.breakLabel".localized(WorkTimeCalculations.formattedTimeInterval(workDay.breakDuration)))
            }
        }
        if let note = workDay.note, !note.isEmpty {
            parts.append(note)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: DS.Spacing.md) {
            if isEditMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.blue : Color.secondary)
                    .font(.title3)
                    .animation(DS.Animation.micro, value: isSelected)
                    // L'état coché passe par le trait .isSelected de la ligne.
                    .accessibilityHidden(true)
            }

            // Jour de la semaine et numéro du jour
            VStack(spacing: 0) {
                Text(workDay.date.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.caption2.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(isToday ? Color.blue : DS.Colors.secondaryText)
                Text(workDay.date.formatted(.dateTime.day()))
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(isToday ? Color.blue : Color.primary)
            }
            .frame(width: dayColumnWidth)

            // Liseré de la couleur du type : les absences ressortent sans badge
            Capsule()
                .fill(workDay.type.color)
                .frame(width: 3)
                .padding(.vertical, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: DS.Spacing.sm) {
                    if workDay.type == .work {
                        Text(workDay.formattedTotalHours)
                            .font(.system(.body, design: .rounded))
                            .fontWeight(.medium)
                            .monospacedDigit()
                    } else {
                        // HStack plutôt que Label : dans une List, Label agrandit l'icône.
                        // Couleur du type sur l'icône seulement : teal et mint sont trop clairs
                        // pour du texte (contraste < 3:1 sur fond clair), le libellé reste en .primary.
                        HStack(spacing: 6) {
                            Image(systemName: workDay.type.icon)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(workDay.type.color)
                                .accessibilityHidden(true)
                            Text(workDay.type.localizedName)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                        }
                    }

                    Spacer()

                    if showsOvertime && workDay.type == .work && workDay.overtimeSeconds != 0 {
                        Text(WorkTimeCalculations.formattedSignedSecondsRounded(workDay.overtimeSeconds))
                            .foregroundStyle(workDay.overtimeSeconds > 0 ? DS.Colors.positive : DS.Colors.negative)
                            .font(.system(.callout, design: .rounded))
                            .fontWeight(.medium)
                            .monospacedDigit()
                    }

                    if workDay.bonusAmount > 0 {
                        Text("+" + (workDay.bonusAmount).decimalText(0))
                            .foregroundStyle(Color.orange)
                            .font(.callout)
                            .fontWeight(.medium)
                    }
                }

                if let detail = detailText {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        // Une ligne d'un coup d'œil ; texte complet aux tailles d'accessibilité.
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                }
            }
        }
        .padding(.vertical, 2)
        .background(isSelected ? Color.blue.opacity(0.08) : Color.clear)
        .animation(DS.Animation.micro, value: isSelected)
    }
}
