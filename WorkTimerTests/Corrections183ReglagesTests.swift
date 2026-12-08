//
//  Corrections183ReglagesTests.swift
//  WorkTimerTests
//
//  Corrections 1.8.3 des réglages : date d'engagement figée au premier lancement,
//  premier réglage de l'horaire sans historique quand aucune journée n'existe avant,
//  et changements reçus d'iCloud relus.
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

    private func date(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: year, month: month, day: day)))
    }

    private func year(_ date: Date) -> Int { calendar.component(.year, from: date) }

    // MARK: - Date d'engagement (constats 0, 5, 12)

    @Test("Date d'engagement jamais réglée : elle reste en 2026 au lancement de 2027")
    func defaultStartDateIsFrozen() throws {
        let store = MemoryKeyValueStore()
        let december = try date(2026, 12, 8)
        let first = UserSettings(store: store, now: december)
        #expect(year(first.vacationStartDate) == 2026)
        #expect(store.values["vacationStartDate"] != nil)

        let nextYear = UserSettings(store: store, now: try date(2027, 1, 4))
        #expect(year(nextYear.vacationStartDate) == 2026)
        #expect(nextYear.vacationStartDate == first.vacationStartDate)
    }

    @Test("Une date d'engagement déjà enregistrée n'est pas remplacée")
    func existingStartDateIsKept() throws {
        let store = MemoryKeyValueStore()
        let hired = try date(2019, 3, 1)
        store.values["vacationStartDate"] = hired.timeIntervalSince1970
        let settings = UserSettings(store: store, now: try date(2027, 1, 4))
        #expect(settings.vacationStartDate == hired)
        #expect(store.values["vacationStartDate"] as? Double == hired.timeIntervalSince1970)
    }

    @Test("La date d'engagement reçue d'iCloud après le lancement l'emporte")
    func remoteStartDateWins() async throws {
        let store = MemoryKeyValueStore()
        let settings = UserSettings(store: store, now: try date(2026, 12, 8))
        #expect(year(settings.vacationStartDate) == 2026)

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
        let tuesday = try date(2026, 12, 8)
        let wednesday = try date(2026, 12, 9)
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
        let tuesday = try date(2026, 12, 8)
        let wednesday = try date(2026, 12, 9)
        var askedDate: Date?
        settings.editContract(effective: wednesday, hasEntriesBefore: { askedDate = $0; return true }) {
            settings.weeklyHours = 40
        }
        #expect(askedDate == wednesday)
        #expect(abs(settings.expectedDailyHours(for: tuesday) - 8.2) < 0.0001)
        #expect(settings.expectedDailyHours(for: wednesday) == 8)
        #expect(settings.latestContractStart == wednesday)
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
