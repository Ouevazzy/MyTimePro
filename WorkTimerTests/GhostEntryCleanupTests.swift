//
//  GhostEntryCleanupTests.swift
//  WorkTimerTests
//
//  Le nettoyage des entrées fantômes (lancement et tâche de fond) ne supprime
//  que les entrées de travail vides : ni horaire, ni heures, ni note.
//

import Foundation
import SwiftData
import Testing
@testable import WorkTimer

@Suite("Nettoyage des entrées fantômes")
@MainActor
struct GhostEntryCleanupTests {
    private let calendar = Calendar.current

    @Test("une journée de travail avec horaires est conservée")
    func workDayWithScheduleIsKept() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 10)))
        let start: Date = try #require(calendar.date(bySettingHour: 8, minute: 0, second: 0, of: day))
        let end: Date = try #require(calendar.date(bySettingHour: 17, minute: 0, second: 0, of: day))
        let entry = WorkDay(date: day, type: .work)
        entry.updateData(startTime: start, endTime: end, breakDuration: 3_600)
        context.insert(entry)
        try context.save()

        #expect(try WorkDay.deleteGhostEntries(in: context) == 0)
        #expect(try remainingIDs(in: context) == [entry.id])
    }

    @Test("une absence à 0 h est conservée")
    func zeroHourAbsenceIsKept() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 11)))
        let absence = WorkDay(date: day, totalHours: 0, type: .vacation)
        context.insert(absence)
        try context.save()

        #expect(try WorkDay.deleteGhostEntries(in: context) == 0)
        #expect(try remainingIDs(in: context) == [absence.id])
    }

    @Test("une entrée de travail vide mais avec une note est conservée")
    func emptyWorkEntryWithNoteIsKept() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 12)))
        let entry = WorkDay(date: day, totalHours: 0, type: .work, note: "Réunion client")
        context.insert(entry)
        try context.save()

        #expect(try WorkDay.deleteGhostEntries(in: context) == 0)
        #expect(try remainingIDs(in: context) == [entry.id])
    }

    @Test("une entrée de travail vide est supprimée, les autres restent")
    func emptyWorkEntryIsDeleted() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 13)))
        let ghost = WorkDay(date: day, totalHours: 0, type: .work)
        let emptyNote = WorkDay(date: day, totalHours: 0, type: .work, note: "")
        let withNote = WorkDay(date: day, totalHours: 0, type: .work, note: "À garder")
        context.insert(ghost)
        context.insert(emptyNote)
        context.insert(withNote)
        try context.save()

        #expect(try WorkDay.deleteGhostEntries(in: context) == 2)
        #expect(try remainingIDs(in: context) == [withNote.id])
    }

    // MARK: - Outils

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([WorkDay.self])
        let configuration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: true,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: configuration)
    }

    private func remainingIDs(in context: ModelContext) throws -> Set<UUID> {
        Set(try context.fetch(FetchDescriptor<WorkDay>()).map(\.id))
    }
}
