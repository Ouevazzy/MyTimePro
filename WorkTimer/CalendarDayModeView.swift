//
//  CalendarDayModeView.swift
//  WorkTimer
//
//  Vue Jour du calendrier : bandeau hebdomadaire, puis véritable ligne horaire.
//

import SwiftUI

struct CalendarDayModeView: View {
    let selectedDate: Date
    /// Jours de la semaine affichée dans le bandeau.
    let weekDates: [Date]
    let holiday: SwissHolidayDay?
    let calendar: Calendar
    let findWorkDays: (Date) -> [WorkDay]
    /// Sélectionne le jour touché dans le bandeau (appelé dans l'animation).
    let onSelectDay: (Date) -> Void
    let onAdd: () -> Void
    let onEdit: (WorkDay) -> Void
    let onDelete: (WorkDay) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(weekDates, id: \.self) { date in
                    let workDay = findWorkDay(for: date)
                    Button {
                        withAnimation(DS.Animation.micro) {
                            onSelectDay(date)
                        }
                    } label: {
                        VStack(spacing: 6) {
                            Text(date.formatted(.dateTime.weekday(.narrow)))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(calendar.isDateInWeekend(date) ? .tertiary : .secondary)

                            ZStack {
                                if calendar.isDate(date, inSameDayAs: selectedDate) {
                                    Circle().fill(Color.primary)
                                } else if calendar.isDateInToday(date) {
                                    Circle().fill(Color.blue)
                                }

                                Text(String(calendar.component(.day, from: date)))
                                    .font(.body.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(
                                        calendar.isDate(date, inSameDayAs: selectedDate)
                                            ? Color(.systemBackground)
                                            : calendar.isDateInToday(date) ? .white : .primary
                                    )
                            }
                            .frame(width: 36, height: 36)

                            Circle()
                                .fill(workDay?.type.color ?? .clear)
                                .frame(width: 5, height: 5)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("calendar-day-\(dateIdentity(for: date))")
                    .accessibilityLabel(accessibilityLabel(for: date, workDay: workDay))
                    // Comme la grille du mois : VoiceOver annonce le jour affiché.
                    .accessibilityAddTraits(calendar.isDate(date, inSameDayAs: selectedDate) ? .isSelected : [])
                }
            }
            .padding(.horizontal, DS.Spacing.sm)
            .padding(.vertical, DS.Spacing.xs)

            Divider()

            HStack(alignment: .firstTextBaseline) {
                Text("calendar.week.short".localized(calendar.component(.weekOfYear, from: selectedDate)))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(formatDate(selectedDate))
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if let holiday {
                        Label(holiday.title, systemImage: "star")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, DS.Spacing.sm)

            Divider()

            WorkDayTimelineView(
                date: selectedDate,
                workDays: findWorkDays(selectedDate),
                calendar: calendar,
                onAdd: onAdd,
                onEdit: onEdit,
                onDelete: onDelete
            )
        }
        .id("day-\(dateIdentity(for: selectedDate))")
        .accessibilityIdentifier("calendar.day-view")
    }

    /// Première entrée du jour, via le dictionnaire pré-calculé (O(1)).
    private func findWorkDay(for date: Date) -> WorkDay? {
        findWorkDays(date).first
    }

    private func dateIdentity(for date: Date) -> String {
        CalendarGridLayout.dateIdentity(for: date, calendar: calendar)
    }

    private func accessibilityLabel(for date: Date, workDay: WorkDay?) -> String {
        var parts = [date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())]

        if calendar.isDateInToday(date) {
            parts.append("calendar.today".localized)
        }

        if let workDay {
            parts.append(workDay.type.localizedName)
        }

        return parts.joined(separator: ", ")
    }

    /// Formatte une date en chaîne localisée
    private func formatDate(_ date: Date) -> String {
        let value = Self.fullDateFormatter.string(from: date)
        guard let first = value.first else { return value }
        return first.uppercased() + value.dropFirst()
    }

    // MARK: - DateFormatters statiques (créés une seule fois)
    private static let fullDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = .autoupdatingCurrent
        f.dateStyle = .full
        return f
    }()
}
