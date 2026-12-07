import WidgetKit
import SwiftUI

// MARK: - Données partagées

// App Group et clés de l'instantané : SharedKeys.swift, partagé avec l'app.

struct WorkTimerEntry: TimelineEntry {
    let date: Date
    let weeklyHours: Double
    let overtimeSeconds: Int
    let vacationBalance: Double
    /// Réglage « heures décimales » de l'app, transmis par l'App Group.
    var useDecimalHours = false
    var needsRefresh = false
    let isPlaceholder: Bool

    static let placeholder = WorkTimerEntry(
        date: .now,
        weeklyHours: 32.5,
        overtimeSeconds: 5_400,
        vacationBalance: 12.5,
        isPlaceholder: true
    )

    static func fromSharedDefaults() -> WorkTimerEntry {
        guard let defaults = UserDefaults(suiteName: SharedKeys.appGroupID),
              let updatedAt = defaults.object(forKey: SharedKeys.Snapshot.updatedAt) as? Double,
              // Semaine ISO du lundi, comme l'app qui calcule « cette semaine » (WorkWeek.swift).
              Calendar.workWeek.isDate(Date(timeIntervalSince1970: updatedAt), inSameWorkWeekAs: .now),
              // Le solde de congés est annuel : au 1er janvier, il faut un nouvel instantané.
              Calendar.workWeek.isDate(Date(timeIntervalSince1970: updatedAt), equalTo: .now, toGranularity: .year) else {
            return WorkTimerEntry(date: .now, weeklyHours: 0, overtimeSeconds: 0, vacationBalance: 0, needsRefresh: true, isPlaceholder: false)
        }
        return WorkTimerEntry(
            date: .now,
            weeklyHours: defaults.double(forKey: SharedKeys.Snapshot.weeklyHours),
            overtimeSeconds: defaults.integer(forKey: SharedKeys.Snapshot.overtimeSeconds),
            vacationBalance: defaults.double(forKey: SharedKeys.Snapshot.vacationBalance),
            useDecimalHours: defaults.bool(forKey: SharedKeys.Snapshot.useDecimalHours),
            isPlaceholder: false
        )
    }
}

// MARK: - Provider

struct WorkTimerProvider: TimelineProvider {
    func placeholder(in context: Context) -> WorkTimerEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (WorkTimerEntry) -> Void) {
        completion(context.isPreview ? .placeholder : .fromSharedDefaults())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WorkTimerEntry>) -> Void) {
        let entry = WorkTimerEntry.fromSharedDefaults()
        // L'app force un reload à chaque modification de données ;
        // le refresh horaire n'est qu'un filet de sécurité.
        let next = Calendar.current.date(byAdding: .hour, value: 1, to: .now) ?? .now
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

// MARK: - Formatage

// Formateur partagé avec l'app et la montre (HoursFormatter.swift), selon le réglage décimal.
extension WorkTimerEntry {
    var hoursFormatter: HoursFormatter { HoursFormatter(useDecimalHours: useDecimalHours) }

    /// Heures de la semaine (« 32h30 » ou « 32.50 h »).
    var formattedWeeklyHours: String { hoursFormatter.string(hours: weeklyHours) }

    /// Solde signé (« +1h30 », « -0h45 »).
    var formattedOvertime: String { hoursFormatter.string(seconds: overtimeSeconds, signed: true) }
}

// MARK: - Vues

struct WorkTimerWidgetEntryView: View {
    var entry: WorkTimerEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if entry.needsRefresh {
            openAppView
        } else {
            familyView
        }
    }

    /// Aucun instantané récent : invite à ouvrir l'app. Dans le cercle de l'écran
    /// verrouillé, trop petit pour un texte, l'icône seule (libellé pour VoiceOver).
    @ViewBuilder private var openAppView: some View {
        if family == .accessoryCircular {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "clock")
                    .font(.title2)
                    .widgetAccentable()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("widget.openApp"))
            .containerBackground(.clear, for: .widget)
        } else {
            Label("widget.openApp", systemImage: "clock")
                .font(.caption)
                .containerBackground(.fill.tertiary, for: .widget)
        }
    }

    @ViewBuilder private var familyView: some View {
        switch family {
        case .accessoryCircular:
            circularView
        case .accessoryRectangular:
            rectangularView
        case .systemMedium:
            mediumView
        default:
            smallView
        }
    }

    // Écran verrouillé — cercle : heures de la semaine, sur le fond standard du système
    private var circularView: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "briefcase.fill")
                    .font(.caption2)
                Text(entry.formattedWeeklyHours)
                    .font(.headline)
                    .minimumScaleFactor(0.6)
                    .widgetAccentable()
            }
            .padding(2)
        }
        .containerBackground(.clear, for: .widget)
    }

    // Écran verrouillé — rectangle : semaine + solde
    private var rectangularView: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "briefcase.fill")
                Text(entry.formattedWeeklyHours)
                    .fontWeight(.semibold)
                    .widgetAccentable()
            }
            .font(.headline)

            // Solde cumulé avec son libellé, pour ne pas le lire comme les heures de la semaine.
            HStack(spacing: 4) {
                Text("widget.balance")
                Text(entry.formattedOvertime)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .containerBackground(.clear, for: .widget)
    }

    // Écran d'accueil — petit : heures de la semaine en héros
    private var smallView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "briefcase.fill")
                    .foregroundStyle(.blue)
                    .widgetAccentable()
                Spacer()
                Image(systemName: "clock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(entry.formattedWeeklyHours)
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.6)
                .widgetAccentable()

            Text("widget.thisWeek")
                .font(.caption)
                .foregroundStyle(.secondary)

            // Solde cumulé d'heures sup, avec son propre libellé (distinct de « Cette semaine »).
            VStack(alignment: .leading, spacing: 0) {
                Text("widget.balance")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Text(entry.formattedOvertime)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(entry.overtimeSeconds >= 0 ? Color("PositiveBalance") : Color("NegativeBalance"))
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    // Écran d'accueil — moyen : semaine + supp + congés
    private var mediumView: some View {
        HStack(spacing: 16) {
            statColumn(
                icon: "briefcase.fill",
                color: .blue,
                value: entry.formattedWeeklyHours,
                label: String(localized: "widget.thisWeek")
            )
            statColumn(
                icon: entry.overtimeSeconds >= 0 ? "arrow.up.circle.fill" : "arrow.down.circle.fill",
                color: entry.overtimeSeconds >= 0 ? Color("PositiveBalance") : Color("NegativeBalance"),
                value: entry.formattedOvertime,
                label: String(localized: "widget.balance")
            )
            statColumn(
                icon: "sun.max.fill",
                color: .orange,
                value: String(format: String(localized: "widget.days.short"), locale: .current, entry.vacationBalance),
                label: String(localized: "widget.vacationRemaining")
            )
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func statColumn(icon: String, color: Color, value: String, label: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(color)
                .widgetAccentable()
            Text(value)
                .font(.system(.title3, design: .rounded))
                .fontWeight(.bold)
                .minimumScaleFactor(0.6)
                .widgetAccentable()
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Widget

struct WorkTimerWidget: Widget {
    let kind = "WorkTimerWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WorkTimerProvider()) { entry in
            WorkTimerWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("widget.displayName")
        .description("widget.description")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

@main
struct WorkTimerWidgetBundle: WidgetBundle {
    var body: some Widget {
        WorkTimerWidget()
        TimerWidget()
        TimerControl()
    }
}

#Preview(as: .systemSmall) {
    WorkTimerWidget()
} timeline: {
    WorkTimerEntry.placeholder
}
