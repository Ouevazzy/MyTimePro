//
//  CalendarMonthView.swift
//  WorkTimer
//
//  Vue Mois du calendrier : scroll vertical continu entre les mois (façon Calendrier Apple).
//

import SwiftUI

struct CalendarMonthView: View {
    let selectedDate: Date
    @Binding var displayDate: Date
    @Binding var scrolledMonth: Date?
    let calendarViewMode: CalendarViewMode
    let preferredDayOfMonth: Int
    let showWeekNumbers: Bool
    let eventDisplayMode: CalendarEventDisplayMode
    let workDaysVersion: Int
    let calendar: Calendar
    let findWorkDays: (Date) -> [WorkDay]
    /// Sélectionne une date ; le booléen indique s'il faut retenir le jour du mois préféré.
    let onSelectDate: (Date, Bool) -> Void
    let onEdit: (WorkDay) -> Void
    let onDelete: (WorkDay) -> Void
    let onAdd: (Date) -> Void

    /// Plage de mois pour le scroll continu : ±10 ans autour du mois courant.
    /// ✅ Calculée une seule fois (241 appels Calendar) au lieu de à chaque render.
    private static let continuousMonthsCache: [Date] = {
        let calendar = CalendarGridLayout.displayCalendar
        let base = CalendarGridLayout.monthDisplayDate(for: Date(), calendar: calendar)
        return (-120...120).compactMap { calendar.date(byAdding: .month, value: $0, to: base) }
    }()

    private var continuousMonths: [Date] { Self.continuousMonthsCache }

    var body: some View {
        let today = calendar.startOfDay(for: Date())

        return ScrollView {
            LazyVStack(spacing: DS.Spacing.md) {
                ForEach(continuousMonths, id: \.self) { month in
                    // ✅ Vue Equatable : un mois n'est re-rendu que si sa sélection,
                    // ses données ou ses réglages changent — pas à chaque tick de scroll.
                    MonthSectionView(
                        month: month,
                        slots: CalendarGridLayout.cachedMonthSlots(for: month, calendar: calendar),
                        selectedDate: calendar.isDate(selectedDate, equalTo: month, toGranularity: .month) ? selectedDate : nil,
                        today: today,
                        showWeekNumbers: showWeekNumbers,
                        eventDisplayMode: eventDisplayMode,
                        workDaysVersion: workDaysVersion,
                        holidayRegion: UserSettings.shared.activeHolidayRegion,
                        calendar: calendar,
                        findWorkDays: findWorkDays,
                        onSelect: { date, workDay in
                            withAnimation(DS.Animation.micro) {
                                onSelectDate(date, true)
                            }
                        },
                        onEdit: onEdit,
                        onDelete: onDelete,
                        onAdd: onAdd
                    )
                    .equatable()
                    .id(month)
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: $scrolledMonth, anchor: .top)
        .scrollIndicators(.hidden)
        .task {
            // Le positionnement initial de scrollPosition dérive avec des hauteurs
            // de sections variables : on re-cible le mois affiché après le premier layout.
            // ✅ .task est annulé automatiquement si la vue disparaît (vs asyncAfter).
            let target = CalendarGridLayout.monthDisplayDate(for: displayDate, calendar: calendar)
            scrolledMonth = nil
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            scrolledMonth = target
        }
        .onChange(of: scrolledMonth) { _, newValue in
            // Le mois visible en haut pilote le titre et le chargement des données
            guard let newValue,
                  !calendar.isDate(newValue, equalTo: displayDate, toGranularity: .month) else { return }
            displayDate = newValue
        }
        .onChange(of: displayDate) { _, newValue in
            // Navigation externe (chevrons, date picker, Siri, Aujourd'hui) → scroll
            guard calendarViewMode == .month else { return }
            let target = CalendarGridLayout.monthDisplayDate(for: newValue, calendar: calendar)
            guard scrolledMonth != target else { return }
            withAnimation(DS.Animation.navigation) { scrolledMonth = target }
        }
        .onScrollPhaseChange { _, newPhase in
            guard newPhase == .idle,
                  let scrolledMonth,
                  !calendar.isDate(selectedDate, equalTo: scrolledMonth, toGranularity: .month),
                  let navigation = CalendarGridLayout.monthNavigation(
                    from: scrolledMonth,
                    preferredDay: preferredDayOfMonth,
                    by: 0,
                    calendar: calendar
                  ) else { return }

            withAnimation(DS.Animation.micro) {
                onSelectDate(navigation.selectedDate, false)
            }
        }
    }
}
