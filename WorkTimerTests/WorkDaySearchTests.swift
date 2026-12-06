import Foundation
import SwiftData
import Testing
@testable import WorkTimer

@Suite("Recherche dans tout l'historique", .serialized)
@MainActor
struct WorkDaySearchTests {
    /// Libellés fixes : les tests ne dépendent pas de la langue de l'appareil.
    private let labels: (WorkDayType) -> String = { type in
        switch type {
        case .work: return "Travail"
        case .vacation: return "Vacances"
        case .halfDayVacation: return "Demi-journée de vacances"
        case .sickLeave: return "Maladie"
        case .compensatory: return "Récupération"
        case .training: return "Formation"
        case .holiday: return "Férié"
        }
    }

    // MARK: - Texte cherché

    @Test("un texte vide ou fait d'espaces garde l'affichage mensuel")
    func blankQueryHasNoDescriptor() {
        #expect(WorkDayHistorySearch.normalizedQuery("") == nil)
        #expect(WorkDayHistorySearch.normalizedQuery("   \n") == nil)
        #expect(WorkDayHistorySearch.normalizedQuery("  client ") == "client")
        #expect(WorkDayHistorySearch.descriptor(for: "  ", typeLabel: labels) == nil)
    }

    @Test("le libellé du type est converti en valeur enregistrée, sans tenir compte des accents")
    func typeLabelMatchesRawValues() {
        let vacation = WorkDayHistorySearch.matchingTypeRawValues(for: "vacances", typeLabel: labels)
        #expect(Set(vacation) == [WorkDayType.vacation.rawValue, WorkDayType.halfDayVacation.rawValue])

        let compensatory = WorkDayHistorySearch.matchingTypeRawValues(for: "recuperation", typeLabel: labels)
        #expect(compensatory == [WorkDayType.compensatory.rawValue])

        #expect(WorkDayHistorySearch.matchingTypeRawValues(for: "réunion", typeLabel: labels).isEmpty)
    }

    @Test("le descripteur limite le nombre de résultats")
    func descriptorHasFetchLimit() throws {
        let descriptor = try #require(WorkDayHistorySearch.descriptor(for: "client", typeLabel: labels))
        #expect(descriptor.fetchLimit == WorkDayHistorySearch.fetchLimit)
        #expect(WorkDayHistorySearch.fetchLimit == 300)
    }

    // MARK: - Requête SwiftData

    @Test("la note est trouvée dans tous les mois, sans tenir compte de la casse ni des accents")
    func noteIsFoundAcrossHistory() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let old = try insert(on: date(2024, 3, 12), note: "Réunion CLIENT à Genève", in: context)
        let recent = try insert(on: date(2026, 11, 4), note: "reunion client", in: context)
        _ = try insert(on: date(2026, 11, 5), note: "Inventaire", in: context)
        _ = try insert(on: date(2026, 10, 1), note: nil, in: context)
        try context.save()

        let results = try search("Réunion client", in: context)

        // Les deux mois sont trouvés, du plus récent au plus ancien.
        #expect(results.map(\.id) == [recent.id, old.id])
    }

    @Test("le libellé d'un type trouve les entrées de ce type")
    func typeLabelFindsEntries() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let vacation = try insert(on: date(2025, 7, 14), type: .vacation, in: context)
        let halfDay = try insert(on: date(2026, 2, 3), type: .halfDayVacation, in: context)
        _ = try insert(on: date(2026, 2, 4), type: .work, note: "Préparer les congés", in: context)
        try context.save()

        let results = try search("VACANCES", in: context)

        #expect(results.map(\.id) == [halfDay.id, vacation.id])
    }

    @Test("le filtre par type s'applique aussi à la recherche")
    func typeFilterRestrictsResults() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let training = try insert(on: date(2025, 5, 20), type: .training, note: "Cours Swift", in: context)
        _ = try insert(on: date(2026, 5, 20), type: .work, note: "Swift en équipe", in: context)
        try context.save()

        let results = try search("swift", type: .training, in: context)

        #expect(results.map(\.id) == [training.id])
    }

    @Test("les entrées marquées supprimées ne sont pas trouvées")
    func deletedEntriesAreIgnored() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let kept = try insert(on: date(2026, 1, 8), note: "Projet Atlas", in: context)
        let removed = try insert(on: date(2026, 1, 9), note: "Projet Atlas", in: context)
        removed.isDeleted = true
        try context.save()

        let results = try search("atlas", in: context)

        #expect(results.map(\.id) == [kept.id])
    }

    @Test("au-delà du plafond, seules les entrées les plus récentes sont gardées")
    func fetchLimitKeepsMostRecent() throws {
        let container = try makeContainer()
        let context = container.mainContext
        var inserted: [WorkDay] = []
        for day in 1...5 {
            inserted.append(try insert(on: date(2026, 6, day), note: "Garde", in: context))
        }
        try context.save()

        let descriptor = try #require(
            WorkDayHistorySearch.descriptor(for: "garde", typeLabel: labels, fetchLimit: 3)
        )
        let results = try context.fetch(descriptor)

        #expect(results.map(\.id) == inserted.suffix(3).reversed().map(\.id))
    }

    // MARK: - Outils

    private func search(_ text: String, type: WorkDayType? = nil, in context: ModelContext) throws -> [WorkDay] {
        let descriptor = try #require(WorkDayHistorySearch.descriptor(for: text, type: type, typeLabel: labels))
        return try context.fetch(descriptor)
    }

    @discardableResult
    private func insert(
        on date: Date,
        type: WorkDayType = .work,
        note: String? = nil,
        in context: ModelContext
    ) -> WorkDay {
        let workDay = WorkDay(date: date, type: type, note: note)
        context.insert(workDay)
        return workDay
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
        let calendar = Calendar.current
        return try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([WorkDay.self])
        let configuration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: configuration)
    }
}
