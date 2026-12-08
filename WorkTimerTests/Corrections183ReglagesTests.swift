//
//  Corrections183ReglagesTests.swift
//  WorkTimerTests
//
//  Corrections 1.8.3 des réglages : date d'engagement enregistrée une fois d'après
//  les journées saisies, premier réglage de l'horaire sans historique quand aucune
//  journée n'existe avant, et changements reçus d'iCloud relus.
//

import Foundation
import SwiftData
import Testing
@testable import WorkTimer

/// Stockage iCloud en mémoire : chaque test a le sien, rien n'est synchronisé.
private final class MemoryKeyValueStore: NSUbiquitousKeyValueStore {
    var values: [String: Any] = [:]

    override func object(forKey aKey: String) -> Any? { values[aKey] }
    override func set(_ anObject: Any?, forKey aKey: String) { values[aKey] = anObject }
    override func set(_ aString: String?, forKey aKey: String) { values[aKey] = aString }
    override func set(_ aData: Data?, forKey aKey: String) { values[aKey] = aData }
    override func set(_ anArray: [Any]?, forKey aKey: String) { values[aKey] = anArray }
    override func set(_ aDictionary: [String: Any]?, forKey aKey: String) { values[aKey] = aDictionary }
    override func set(_ value: Int64, forKey aKey: String) { values[aKey] = value }
    override func set(_ value: Double, forKey aKey: String) { values[aKey] = value }
    override func set(_ value: Bool, forKey aKey: String) { values[aKey] = value }
    override func removeObject(forKey aKey: String) { values[aKey] = nil }
    override func string(forKey aKey: String) -> String? { values[aKey] as? String }
    override func array(forKey aKey: String) -> [Any]? { values[aKey] as? [Any] }
    override func dictionary(forKey aKey: String) -> [String: Any]? { values[aKey] as? [String: Any] }
    override func data(forKey aKey: String) -> Data? { values[aKey] as? Data }
    override func longLong(forKey aKey: String) -> Int64 { (values[aKey] as? NSNumber)?.int64Value ?? 0 }
    override func double(forKey aKey: String) -> Double { (values[aKey] as? NSNumber)?.doubleValue ?? 0 }
    override func bool(forKey aKey: String) -> Bool { (values[aKey] as? NSNumber)?.boolValue ?? false }
    override var dictionaryRepresentation: [String: Any] { values }
}

@MainActor
@Suite("Corrections 1.8.3 — réglages", .serialized)
struct Corrections183ReglagesTests {
    private let calendar = Calendar.current

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
    }

    private func year(_ date: Date) -> Int { calendar.component(.year, from: date) }

    // MARK: - Date d'engagement (constats 0, 5, 12)

    private func makeContext() throws -> ModelContext {
        let schema = Schema([WorkDay.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(
            schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        return ModelContext(container)
    }

    /// Année enregistrée au premier lancement de la 1.8.3 à `now`, avec `entries` dans la base.
    private func seededYear(now: Date, entries: [Date]) throws -> Int {
        let context = try makeContext()
        for day in entries { context.insert(WorkDay(date: day, totalHours: 8)) }
        try context.save()
        let store = MemoryKeyValueStore()
        let settings = UserSettings(store: store, now: now)
        settings.seedVacationStartDateIfMissing(using: context, now: now)
        // Valeur déduite : sous sa propre clé, jamais sous celle du choix de l'utilisateur.
        let stored = try #require(store.values["vacationStartDate.seed"] as? Double)
        #expect(stored == settings.vacationStartDate.timeIntervalSince1970)
        #expect(store.values["vacationStartDate"] == nil)
        #expect(calendar.component(.month, from: settings.vacationStartDate) == 1)
        #expect(calendar.component(.day, from: settings.vacationStartDate) == 1)
        return year(settings.vacationStartDate)
    }

    @Test("Le lancement n'enregistre rien : 1er janvier de l'année en cours en mémoire")
    func launchDoesNotSeed() throws {
        let store = MemoryKeyValueStore()
        let settings = UserSettings(store: store, now: try date(2027, 1, 5))
        #expect(settings.vacationStartDate == (try date(2027, 1, 1, hour: 12)))
        #expect(store.values["vacationStartDate"] == nil)
        #expect(store.values["vacationStartDate.seed"] == nil)
    }

    @Test("Décembre 2026, journées en 2025 et 2026 : 2026")
    func seedDecember2026() throws {
        let entries = [try date(2025, 3, 10), try date(2026, 11, 30)]
        #expect(try seededYear(now: try date(2026, 12, 8), entries: entries) == 2026)
    }

    @Test("Premier lancement le 5 janvier 2027, journées en 2026 : 2026")
    func seedEarlyJanuary2027() throws {
        let entries = [try date(2026, 6, 1), try date(2026, 12, 22)]
        #expect(try seededYear(now: try date(2027, 1, 5), entries: entries) == 2026)
    }

    @Test("Janvier 2028, journées en 2027 : 2027")
    func seedJanuary2028() throws {
        let entries = [try date(2026, 2, 2), try date(2027, 10, 4)]
        #expect(try seededYear(now: try date(2028, 1, 10), entries: entries) == 2027)
    }

    @Test("Nouvelle installation en 2027 : rien tant que la base est vide, puis 2027")
    func seedFreshInstall2027() throws {
        // Base vide (journées pas encore arrivées d'iCloud, ou vraie nouvelle
        // installation) : rien n'est enregistré, l'année en cours reste en mémoire.
        let store = MemoryKeyValueStore()
        let settings = UserSettings(store: store, now: try date(2027, 3, 1))
        settings.seedVacationStartDateIfMissing(using: try makeContext(), now: try date(2027, 3, 1))
        #expect(store.values["vacationStartDate.seed"] == nil)
        #expect(year(settings.vacationStartDate) == 2027)
        // Une journée de l'année en cours seulement : 2027.
        #expect(try seededYear(now: try date(2027, 3, 1), entries: [try date(2027, 2, 1)]) == 2027)
    }

    @Test("Une date choisie par l'utilisateur l'emporte sur la valeur déduite, même arrivée après")
    func userDateBeatsSeed() throws {
        let store = MemoryKeyValueStore()
        let settings = UserSettings(store: store, now: try date(2027, 1, 5))
        settings.seedVacationStartDateIfMissing(latestEntryBeforeCurrentYear: try date(2026, 6, 1),
                                                now: try date(2027, 1, 5))
        // Un autre appareil enregistre le choix de l'utilisateur.
        let hired = try date(2024, 3, 1)
        store.values["vacationStartDate"] = hired.timeIntervalSince1970
        let reloaded = UserSettings(store: store, now: try date(2027, 1, 6))
        #expect(reloaded.vacationStartDate == hired)
        // Un appareil en retard qui déduit encore ne touche pas au choix de l'utilisateur.
        store.values["vacationStartDate.seed"] = nil
        reloaded.seedVacationStartDateIfMissing(latestEntryBeforeCurrentYear: nil, now: try date(2027, 1, 6))
        #expect(store.values["vacationStartDate"] as? Double == hired.timeIntervalSince1970)
        #expect(reloaded.vacationStartDate == hired)
    }

    @Test("Tout effacer : plus de date enregistrée, 1er janvier à midi en mémoire")
    func resetClearsStoredStartDate() throws {
        let store = MemoryKeyValueStore()
        let settings = UserSettings(store: store, now: try date(2027, 1, 5))
        settings.vacationStartDate = try date(2024, 3, 1)
        #expect(store.values["vacationStartDate"] != nil)
        settings.resetToDefaults()
        #expect(store.values["vacationStartDate"] == nil)
        #expect(store.values["vacationStartDate.seed"] == nil)
        #expect(settings.vacationStartDate == (try date(2027, 1, 1, hour: 12)))
    }

    @Test("Règle de l'année : au moins 2026, au plus l'année en cours")
    func seedYearRule() throws {
        #expect(UserSettings.seedVacationStartYear(latestEntryBeforeCurrentYear: try date(2024, 5, 1),
                                                   now: try date(2026, 12, 8)) == 2026)
        #expect(UserSettings.seedVacationStartYear(latestEntryBeforeCurrentYear: try date(2026, 5, 1),
                                                   now: try date(2029, 2, 1)) == 2026)
        #expect(UserSettings.seedVacationStartYear(latestEntryBeforeCurrentYear: nil,
                                                   now: try date(2029, 2, 1)) == 2029)
        // Horloge en retard sur les données : jamais au-delà de l'année en cours.
        #expect(UserSettings.seedVacationStartYear(latestEntryBeforeCurrentYear: try date(2025, 5, 1),
                                                   now: try date(2025, 6, 1)) == 2025)
    }

    @Test("Date enregistrée : elle reste en 2026 aux lancements suivants")
    func seededStartDateIsFrozen() throws {
        let store = MemoryKeyValueStore()
        let first = UserSettings(store: store, now: try date(2027, 1, 5))
        first.seedVacationStartDateIfMissing(latestEntryBeforeCurrentYear: try date(2026, 12, 22),
                                             now: try date(2027, 1, 5))
        #expect(year(first.vacationStartDate) == 2026)

        let later = UserSettings(store: store, now: try date(2028, 1, 4))
        #expect(later.vacationStartDate == first.vacationStartDate)
        later.seedVacationStartDateIfMissing(latestEntryBeforeCurrentYear: try date(2027, 12, 1),
                                             now: try date(2028, 1, 4))
        #expect(later.vacationStartDate == first.vacationStartDate)
    }

    @Test("Date enregistrée : la même année relue dans un autre fuseau")
    func seededStartDateSurvivesTimeZones() throws {
        let store = MemoryKeyValueStore()
        let settings = UserSettings(store: store, now: try date(2026, 12, 8))
        settings.seedVacationStartDateIfMissing(latestEntryBeforeCurrentYear: try date(2025, 6, 1),
                                                now: try date(2026, 12, 8))
        for identifier in ["Europe/Zurich", "Europe/London", "America/New_York", "Asia/Tokyo"] {
            var other = Calendar(identifier: .gregorian)
            other.timeZone = try #require(TimeZone(identifier: identifier))
            #expect(other.component(.year, from: settings.vacationStartDate) == 2026, "\(identifier)")
        }
    }

    @Test("Une date d'engagement déjà enregistrée n'est pas remplacée")
    func existingStartDateIsKept() throws {
        let store = MemoryKeyValueStore()
        let hired = try date(2019, 3, 1)
        store.values["vacationStartDate"] = hired.timeIntervalSince1970
        let settings = UserSettings(store: store, now: try date(2027, 1, 4))
        #expect(settings.vacationStartDate == hired)

        let context = try makeContext()
        context.insert(WorkDay(date: try date(2026, 12, 22), totalHours: 8))
        try context.save()
        settings.seedVacationStartDateIfMissing(using: context, now: try date(2027, 1, 4))
        settings.seedVacationStartDateIfMissing(latestEntryBeforeCurrentYear: nil, now: try date(2027, 1, 4))
        #expect(settings.vacationStartDate == hired)
        #expect(store.values["vacationStartDate"] as? Double == hired.timeIntervalSince1970)
    }

    @Test("Dernière journée d'avant l'année : tout type, supprimées et année en cours ignorées")
    func latestEntryBeforeCurrentYear() throws {
        let context = try makeContext()
        let now = try date(2027, 1, 5)
        #expect(try UserSettings.latestEntryDate(beforeYearOf: now, in: context) == nil)

        context.insert(WorkDay(date: try date(2026, 3, 2), totalHours: 8))
        context.insert(WorkDay(date: try date(2026, 12, 23), type: .vacation))
        context.insert(WorkDay(date: try date(2027, 1, 4), totalHours: 8))
        let deleted = WorkDay(date: try date(2026, 12, 30), totalHours: 8)
        deleted.isDeleted = true
        context.insert(deleted)
        try context.save()
        #expect(try UserSettings.latestEntryDate(beforeYearOf: now, in: context) == (try date(2026, 12, 23)))
    }

    @Test("La date d'engagement reçue d'iCloud après le lancement l'emporte")
    func remoteStartDateWins() async throws {
        let store = MemoryKeyValueStore()
        let settings = UserSettings(store: store, now: try date(2026, 12, 8))
        settings.seedVacationStartDateIfMissing(latestEntryBeforeCurrentYear: nil, now: try date(2026, 12, 8))
        #expect(year(settings.vacationStartDate) == 2026)
        #expect(store.values["vacationStartDate.seed"] != nil)

        // Premier téléchargement d'iCloud sur un nouvel appareil : la valeur des
        // autres appareils remplace celle écrite au lancement.
        let hired = try date(2018, 8, 15)
        store.values["vacationStartDate"] = hired.timeIntervalSince1970
        NotificationCenter.default.post(
            name: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store,
            userInfo: [NSUbiquitousKeyValueStoreChangedKeysKey: ["vacationStartDate"]])

        for _ in 0..<50 where settings.vacationStartDate != hired {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(settings.vacationStartDate == hired)
        #expect(store.values["vacationStartDate"] as? Double == hired.timeIntervalSince1970)
    }

    // MARK: - Premier réglage de l'horaire (constat 1)

    @Test("Aucune journée avant la date d'effet : le nouvel horaire vaut aussi pour les jours passés")
    func firstEditWithoutEntriesKeepsNoHistory() throws {
        let settings = UserSettings(store: nil) // 41 h sur 5 jours par défaut
        let tuesday = try date(2026, 3, 10)
        let wednesday = try date(2026, 3, 11)
        settings.editContract(effective: wednesday, hasEntriesBefore: { _ in false }) {
            settings.weeklyHours = 40
        }
        settings.editContract(effective: wednesday, hasEntriesBefore: { _ in false }) {
            settings.hourlyRate = 30
        }
        #expect(settings.expectedDailyHours(for: tuesday) == 8)
        #expect(settings.expectedDailyHours(for: wednesday) == 8)
        #expect(settings.hourlyRate(for: tuesday) == 30)
        #expect(settings.latestContractStart == .distantPast)
    }

    @Test("Une journée avant la date d'effet : l'ancien horaire est gardé pour le passé")
    func editWithEarlierEntryKeepsHistory() throws {
        let settings = UserSettings(store: nil)
        let tuesday = try date(2026, 3, 10)
        let wednesday = try date(2026, 3, 11)
        var askedDate: Date?
        settings.editContract(effective: wednesday, hasEntriesBefore: { askedDate = $0; return true }) {
            settings.weeklyHours = 40
        }
        #expect(askedDate == wednesday)
        #expect(abs(settings.expectedDailyHours(for: tuesday) - 8.2) < 0.0001)
        #expect(settings.expectedDailyHours(for: wednesday) == 8)
        #expect(settings.latestContractStart == wednesday)
    }

    @Test("Historique existant : il est prolongé même sans journée locale avant la date d'effet")
    func existingHistoryIsAlwaysExtended() throws {
        let settings = UserSettings(store: nil)
        let march2 = try date(2026, 3, 2)
        let tuesday = try date(2026, 3, 10)
        let wednesday = try date(2026, 3, 11)
        settings.editContract(effective: tuesday, hasEntriesBefore: { _ in true }) {
            settings.weeklyHours = 40
        }
        #expect(settings.latestContractStart == tuesday)

        // Nouvel appareil : journées pas encore arrivées d'iCloud. L'historique
        // existe déjà, donc la question n'est même pas posée.
        var asked = false
        settings.editContract(effective: wednesday, hasEntriesBefore: { _ in asked = true; return false }) {
            settings.weeklyHours = 35
        }
        #expect(!asked)
        #expect(settings.latestContractStart == wednesday)
        #expect(abs(settings.expectedDailyHours(for: march2) - 8.2) < 0.0001)
        #expect(settings.expectedDailyHours(for: tuesday) == 8)
        #expect(settings.expectedDailyHours(for: wednesday) == 7)
    }

    @Test("Date d'effet future : l'horaire actuel est gardé jusque-là, même sans journée")
    func futureEffectiveDateKeepsCurrentContract() throws {
        let settings = UserSettings(store: nil) // 41 h sur 5 jours par défaut
        let today = Calendar.current.startOfDay(for: Date())
        let future = try #require(Calendar.current.date(byAdding: .day, value: 30, to: today))
        var asked = false
        settings.editContract(effective: future, hasEntriesBefore: { _ in asked = true; return false }) {
            settings.weeklyHours = 32
        }
        #expect(!asked)
        #expect(settings.latestContractStart == future)
        if settings.expectedDailyHours(for: today) > 0 {
            #expect(abs(settings.expectedDailyHours(for: today) - 8.2) < 0.0001)
        }
    }

    @Test("Recherche d'une journée avant la date d'effet")
    func hasEntriesBeforeEffectiveDate() throws {
        let schema = Schema([WorkDay.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(
            schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let effective = try date(2026, 12, 9).addingTimeInterval(15 * 3600)
        #expect(!WorkTimeSettingsSection.hasEntries(before: effective, in: context))

        // Une journée le jour même ou une journée supprimée ne compte pas.
        context.insert(WorkDay(date: try date(2026, 12, 9), totalHours: 8))
        let deleted = WorkDay(date: try date(2026, 12, 1), totalHours: 8)
        deleted.isDeleted = true
        context.insert(deleted)
        try context.save()
        #expect(!WorkTimeSettingsSection.hasEntries(before: effective, in: context))

        context.insert(WorkDay(date: try date(2026, 12, 8), totalHours: 8))
        try context.save()
        #expect(WorkTimeSettingsSection.hasEntries(before: effective, in: context))
    }
}
