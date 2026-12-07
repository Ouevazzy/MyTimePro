//
//  WorkDaysListLoader.swift
//  WorkTimer
//
//  Chargement et recherche de la liste des journées (lecture seule) :
//  mois visible, recherche dans tout l'historique, sections par semaine.
//

import Foundation
import SwiftData

/// Journées d'une semaine affichées dans une section de la liste.
struct WorkDayListSection: Identifiable {
    let date: Date
    let days: [WorkDay]

    var id: Date { date }
}

struct WorkDayMonthSelection: Hashable {
    let startDate: Date
    let year: Int
    let month: Int

    init(date: Date, calendar: Calendar = .current) {
        let components = calendar.dateComponents([.year, .month], from: date)
        let normalizedDate = calendar.date(from: DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: components.year,
            month: components.month,
            day: 1
        )) ?? calendar.startOfDay(for: date)

        startDate = calendar.startOfDay(for: normalizedDate)
        year = components.year ?? calendar.component(.year, from: startDate)
        month = components.month ?? calendar.component(.month, from: startDate)
    }

    func addingMonths(_ value: Int, calendar: Calendar = .current) -> WorkDayMonthSelection? {
        guard let date = calendar.date(byAdding: .month, value: value, to: startDate) else {
            return nil
        }

        return WorkDayMonthSelection(date: date, calendar: calendar)
    }

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        calendar.component(.year, from: date) == year &&
        calendar.component(.month, from: date) == month
    }

    /// Date proposée par le bouton + : aujourd'hui si le mois affiché contient aujourd'hui,
    /// sinon le 1er du mois affiché (même règle que CalendarView.beginAddingWorkDay).
    func defaultEntryDate(today: Date = Date(), calendar: Calendar = .current) -> Date {
        contains(today, calendar: calendar) ? calendar.startOfDay(for: today) : startDate
    }
}

/// Recherche dans tout l'historique : la liste ne charge qu'un mois, la recherche
/// interroge la base entière (note et libellé du type), des plus récentes aux plus anciennes.
enum WorkDayHistorySearch {
    /// Plafond de résultats : une recherche très large reste rapide à afficher.
    static let fetchLimit = 300

    /// Texte cherché sans espaces de bord, ou nil s'il est vide.
    static func normalizedQuery(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Types dont le libellé traduit contient le texte cherché. Le libellé n'est pas
    /// enregistré en base : on le convertit en `typeRawValue` avant la requête.
    static func matchingTypeRawValues(
        for query: String,
        typeLabel: (WorkDayType) -> String = { $0.localizedName }
    ) -> [String] {
        WorkDayType.allCases
            .filter { typeLabel($0).localizedStandardContains(query) }
            .map(\.rawValue)
    }

    /// Requête sur tout l'historique, insensible à la casse et aux accents
    /// (`localizedStandardContains`), triée par date décroissante.
    /// Renvoie nil si le texte est vide : la liste garde alors son affichage mensuel.
    static func descriptor(
        for text: String,
        type: WorkDayType? = nil,
        typeLabel: (WorkDayType) -> String = { $0.localizedName },
        fetchLimit: Int = WorkDayHistorySearch.fetchLimit
    ) -> FetchDescriptor<WorkDay>? {
        guard let query = normalizedQuery(text) else { return nil }
        let typeRawValues = matchingTypeRawValues(for: query, typeLabel: typeLabel)

        let predicate: Predicate<WorkDay>
        if let requiredType = type?.rawValue {
            predicate = #Predicate<WorkDay> { workDay in
                !workDay.isDeleted &&
                workDay.typeRawValue == requiredType &&
                ((workDay.note?.localizedStandardContains(query) ?? false) ||
                 typeRawValues.contains(workDay.typeRawValue))
            }
        } else {
            predicate = #Predicate<WorkDay> { workDay in
                !workDay.isDeleted &&
                ((workDay.note?.localizedStandardContains(query) ?? false) ||
                 typeRawValues.contains(workDay.typeRawValue))
            }
        }

        var descriptor = FetchDescriptor<WorkDay>(
            predicate: predicate,
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = fetchLimit
        return descriptor
    }
}

/// Lectures SwiftData et calculs de la liste ; l'état reste dans WorkDaysListView.
enum WorkDaysListLoader {
    /// Totaux du mois affichés par MonthlyStatsHeader.
    typealias MonthlyStats = (totalHours: Double, overtimeSeconds: Int, totalBonus: Double)

    /// Journées du mois demandé, des plus récentes aux plus anciennes.
    /// Renvoie nil si le mois ne peut pas être calculé.
    /// ✅ Perf Apple WWDC23: FetchDescriptor ciblé avec prédicat SQL au lieu de filter() en mémoire.
    /// propertiesToFetch: seuls les champs nécessaires à l'affichage sont chargés.
    static func fetchMonth(
        _ requestedMonth: WorkDayMonthSelection,
        in modelContext: ModelContext,
        calendar: Calendar = .current
    ) throws -> [WorkDay]? {
        guard let startOfMonth = calendar.date(from: DateComponents(year: requestedMonth.year, month: requestedMonth.month, day: 1)),
              let endOfMonth = calendar.date(byAdding: .month, value: 1, to: startOfMonth) else {
            return nil
        }

        // ✅ Prédicat SQL : filtré en base, pas en mémoire
        var descriptor = FetchDescriptor<WorkDay>(
            predicate: #Predicate<WorkDay> { workDay in
                workDay.date >= startOfMonth &&
                workDay.date < endOfMonth &&
                !workDay.isDeleted
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )

        // ✅ propertiesToFetch : charge uniquement les champs utilisés dans la liste
        // Les champs non listés sont chargés à la demande (faulting automatique)
        descriptor.propertiesToFetch = [
            \.id, \.date, \.typeRawValue, \.totalHours,
            \.overtimeSeconds, \.bonusAmount, \.note,
            \.startTime, \.endTime, \.breakDuration,
            \.isDeleted, \.modifiedAt
        ]

        return try modelContext.fetch(descriptor)
    }

    /// Cherche le texte dans tout l'historique (lecture seule).
    /// Renvoie nil si le texte est vide : la liste garde alors son affichage mensuel.
    static func fetchHistory(
        _ query: String,
        type: WorkDayType?,
        in modelContext: ModelContext
    ) throws -> [WorkDay]? {
        guard var descriptor = WorkDayHistorySearch.descriptor(for: query, type: type) else {
            return nil
        }
        descriptor.propertiesToFetch = [
            \.id, \.date, \.typeRawValue, \.totalHours,
            \.overtimeSeconds, \.bonusAmount, \.note,
            \.startTime, \.endTime, \.breakDuration,
            \.isDeleted, \.modifiedAt
        ]

        return try modelContext.fetch(descriptor)
    }

    /// Filtre les WorkDays du mois déjà chargé, sans nouveau passage SwiftData.
    static func filter(_ workDays: [WorkDay], searchText: String, type selectedType: WorkDayType?) -> [WorkDay] {
        let normalizedSearchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return workDays.filter { workDay in
            let matchesType = selectedType == nil || workDay.type == selectedType
            let matchesSearch = normalizedSearchText.isEmpty ||
                (workDay.note?.localizedStandardContains(normalizedSearchText) ?? false) ||
                workDay.type.localizedName.localizedStandardContains(normalizedSearchText)

            return matchesType && matchesSearch
        }
    }

    /// Sections par semaine : on voit plus de jours à l'écran et le total de chaque semaine.
    /// Semaine ISO du lundi, commune à toute l'app (`Calendar.workWeek`).
    static func weekSections(from workDays: [WorkDay]) -> [WorkDayListSection] {
        let calendar = Calendar.workWeek
        let byWeek = Dictionary(grouping: workDays) { workDay in
            calendar.dateInterval(of: .weekOfYear, for: workDay.date)?.start ?? dayOnly(from: workDay.date)
        }
        return byWeek.keys.sorted(by: >).map { weekStart in
            WorkDayListSection(
                date: weekStart,
                days: byWeek[weekStart, default: []].sorted { $0.date > $1.date }
            )
        }
    }

    static func monthlyStats(from workDays: [WorkDay]) -> MonthlyStats {
        var totalHours = 0.0
        var overtimeSeconds = 0
        var totalBonus = 0.0

        for workDay in workDays {
            totalHours += workDay.totalHours
            overtimeSeconds += workDay.overtimeSeconds
            totalBonus += workDay.bonusAmount
        }

        return (totalHours, overtimeSeconds, totalBonus)
    }

    /// Normalise la date à 00:00 (début de journée)
    private static func dayOnly(from date: Date) -> Date {
        Calendar.current.startOfDay(for: date)
    }
}
