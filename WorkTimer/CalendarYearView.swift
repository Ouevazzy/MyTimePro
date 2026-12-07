//
//  CalendarYearView.swift
//  WorkTimer
//
//  Vue Année du calendrier : défilement continu des années.
//

import SwiftUI

struct CalendarYearView: View {
    let selectedDate: Date
    let displayDate: Date
    let calendar: Calendar
    let onSelectMonth: (Date) -> Void

    private static let continuousYearsCache: [Int] = {
        let currentYear = CalendarGridLayout.displayCalendar.component(.year, from: Date())
        return Array((currentYear - 10)...(currentYear + 10))
    }()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: DS.Spacing.xl) {
                    ForEach(Self.continuousYearsCache, id: \.self) { year in
                        YearSectionView(
                            year: year,
                            selectedDate: selectedDate,
                            today: calendar.startOfDay(for: Date()),
                            calendar: calendar,
                            onSelectMonth: onSelectMonth
                        )
                        .id(year)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, DS.Spacing.md)
            }
            .scrollIndicators(.hidden)
            .task {
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled else { return }
                proxy.scrollTo(calendar.component(.year, from: displayDate), anchor: .top)
            }
            .onChange(of: displayDate) { _, newValue in
                withAnimation(DS.Animation.navigation) {
                    proxy.scrollTo(calendar.component(.year, from: newValue), anchor: .top)
                }
            }
        }
        .accessibilityIdentifier("calendar.year-view")
    }
}
