//
//  WatchAddDayView.swift
//  WorkTimerWatch
//
//  Saisie rapide d'une journée depuis la montre (envoyée à l'iPhone).
//

import SwiftUI

struct WatchAddDayView: View {
    @Environment(WatchLink.self) private var link

    @State private var date = Date()
    @State private var startTime = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var endTime = Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var breakMinutes = 60
    @State private var type: WatchDayType = .work
    @State private var bonus = 0
    /// Les dernières heures de l'iPhone ne remplacent les valeurs qu'une fois,
    /// pour ne pas écraser une saisie en cours au retour sur l'onglet.
    @State private var didPrefill = false

    private var isValid: Bool {
        guard type.isWork else { return true }
        let range = workRange(on: Calendar.current.startOfDay(for: date), calendar: .current)
        return range.end.timeIntervalSince(range.start) > TimeInterval(breakMinutes * 60)
    }

    var body: some View {
        Form {
            Picker("watch.add.type".loc, selection: $type) {
                ForEach(WatchDayType.allCases) { t in
                    Label(t.label, systemImage: t.icon).tag(t)
                }
            }

            DatePicker("watch.add.date".loc, selection: $date, displayedComponents: .date)

            if type.isWork {
                DatePicker("watch.add.start".loc, selection: $startTime, displayedComponents: .hourAndMinute)
                DatePicker("watch.add.end".loc, selection: $endTime, displayedComponents: .hourAndMinute)
                Stepper(value: $breakMinutes, in: 0...480, step: 15) {
                    Text(String(format: "watch.add.break".loc, breakMinutes))
                }
                Stepper(value: $bonus, in: 0...500, step: 5) {
                    Text(String(format: "watch.add.bonus".loc, bonus))
                }
                if !isValid {
                    Text("watch.add.invalid".loc)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }

            Button {
                save()
            } label: {
                Label("watch.add.save".loc, systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!isValid)
            if !link.submissionStatus.isEmpty {
                Text(("watch.add." + link.submissionStatus).loc)
                    .font(.footnote)
            }
        }
        .navigationTitle("watch.tab.add".loc)
        .onAppear(perform: prefillWithLastTimes)
    }

    /// Reprend les dernières heures saisies sur l'iPhone (début, fin, pause),
    /// comme le formulaire de l'iPhone ; sans elles, 8h-17h et 1 h restent.
    private func prefillWithLastTimes() {
        // Rien reçu de l'iPhone pour l'instant : on réessaiera au prochain affichage.
        guard !didPrefill, link.lastStartMinutes != nil || link.lastBreakSeconds != nil else { return }
        didPrefill = true
        let calendar = Calendar.current
        let today = Date()
        if let minutes = link.lastStartMinutes, let time = clockTime(minutes: minutes, on: today, calendar: calendar) {
            startTime = time
        }
        if let minutes = link.lastEndMinutes, let time = clockTime(minutes: minutes, on: today, calendar: calendar) {
            endTime = time
        }
        if let seconds = link.lastBreakSeconds, seconds >= 0 {
            // Minute exacte, dans les bornes du Stepper.
            breakMinutes = min(max(Int((seconds / 60).rounded()), 0), 480)
        }
    }

    private func clockTime(minutes: Int, on day: Date, calendar: Calendar) -> Date? {
        guard (0..<24 * 60).contains(minutes) else { return nil }
        return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
    }

    private func save() {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        let (start, end) = workRange(on: day, calendar: calendar)

        link.createDay(
            date: day,
            type: type.rawValue,
            start: start,
            end: end,
            breakSeconds: TimeInterval(breakMinutes * 60),
            bonus: Double(bonus)
        )


    }

    /// Plage de travail du jour choisi. Une fin avant le début désigne
    /// le lendemain (session de nuit), comme sur l'iPhone.
    private func workRange(on day: Date, calendar: Calendar) -> (start: Date, end: Date) {
        let start = combine(day: day, time: startTime, calendar: calendar)
        var end = combine(day: day, time: endTime, calendar: calendar)
        if end < start {
            end = calendar.date(byAdding: .day, value: 1, to: end) ?? end
        }
        return (start, end)
    }

    private func combine(day: Date, time: Date, calendar: Calendar) -> Date {
        let c = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.date(bySettingHour: c.hour ?? 0, minute: c.minute ?? 0, second: 0, of: day) ?? day
    }
}

#Preview {
    WatchAddDayView().environment(WatchLink.shared)
}
