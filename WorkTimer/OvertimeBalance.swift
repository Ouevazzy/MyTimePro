//
//  OvertimeBalance.swift
//  WorkTimer
//
//  Solde cumulé d'heures supplémentaires, sur le modèle des congés : solde de
//  départ saisi dans les réglages, puis report automatique d'une année sur
//  l'autre. Le solde ne repart donc jamais à zéro au 1er janvier.
//
//  Solde à une date D = solde de départ + somme des `overtimeSeconds` des entrées
//  actives (non supprimées) jusqu'à D incluse. Si le solde de départ est daté
//  (« Solde au… »), seules les entrées des jours suivants comptent : un solde
//  communiqué par l'employeur contient déjà les heures antérieures. Mêmes règles que
//  `WorkTimeCalculations.activePeriodStats` : chaque entrée active compte, y compris
//  plusieurs entrées le même jour (le solde du jour n'est porté que par l'une d'elles).
//

import Foundation
import SwiftData

enum OvertimeBalance {

    /// Solde de départ (heures, éventuellement négatif) converti en secondes.
    /// Une valeur non finie compte pour zéro.
    static func initialSeconds(hours: Double) -> Int {
        guard hours.isFinite else { return 0 }
        return Int((hours * 3600).rounded())
    }

    /// Somme des soldes journaliers des entrées actives dans [start, end).
    /// `start == nil` : depuis la première entrée.
    /// Requête limitée aux champs utiles (pas de chargement complet des entrées).
    static func entriesSeconds(
        from start: Date? = nil,
        to end: Date,
        in modelContext: ModelContext
    ) throws -> Int {
        let lowerBound = start ?? .distantPast
        var descriptor = FetchDescriptor<WorkDay>(
            predicate: #Predicate<WorkDay> { day in
                day.date >= lowerBound &&
                day.date < end &&
                !day.isDeleted
            }
        )
        descriptor.propertiesToFetch = [\.date, \.overtimeSeconds, \.isDeleted]
        let days = try modelContext.fetch(descriptor)

        // Mêmes règles que activePeriodStats : entrées supprimées ignorées, fenêtre [start, end).
        var total = 0
        for day in days {
            guard !day.isDeleted else { continue }
            guard day.date >= lowerBound && day.date < end else { continue }
            total += day.overtimeSeconds
        }
        return total
    }

    /// Premier jour compté après le solde de départ : le lendemain de la date du
    /// solde, ou `nil` (toutes les entrées) si le solde n'est pas daté.
    static func countedStart(after balanceDate: Date?, calendar: Calendar = .current) -> Date? {
        guard let balanceDate else { return nil }
        return endOfDay(balanceDate, calendar: calendar)
    }

    /// Fin (exclue) de la période comptée pour une année : le 1er janvier suivant,
    /// ou la fin d'aujourd'hui pour l'année en cours (les entrées futures sont ignorées).
    /// Pour une année future, la période s'arrête aussi à la fin d'aujourd'hui.
    static func countedEnd(forYear year: Int, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard let startOfYear = calendar.date(from: DateComponents(year: year)),
              let endOfYear = calendar.date(byAdding: .year, value: 1, to: startOfYear),
              let endOfToday = endOfDay(now, calendar: calendar) else { return nil }
        return min(endOfYear, endOfToday)
    }

    /// Solde cumulé à la fin de la journée `date` incluse : solde de départ et
    /// entrées actives jusqu'à cette date (depuis le lendemain de `balanceDate` si
    /// le solde de départ est daté), sans les entrées postérieures.
    static func balanceSeconds(
        through date: Date,
        initialSeconds: Int,
        balanceDate: Date? = nil,
        in modelContext: ModelContext,
        calendar: Calendar = .current
    ) throws -> Int {
        guard let end = endOfDay(date, calendar: calendar) else { return initialSeconds }
        let start = countedStart(after: balanceDate, calendar: calendar)
        return initialSeconds + (try entriesSeconds(from: start, to: end, in: modelContext))
    }

    /// Solde cumulé à la fin de l'année `year` (jusqu'à aujourd'hui inclus pour
    /// l'année en cours).
    static func balanceSeconds(
        atEndOfYear year: Int,
        initialSeconds: Int,
        balanceDate: Date? = nil,
        in modelContext: ModelContext,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> Int {
        guard let end = countedEnd(forYear: year, now: now, calendar: calendar) else { return initialSeconds }
        let start = countedStart(after: balanceDate, calendar: calendar)
        return initialSeconds + (try entriesSeconds(from: start, to: end, in: modelContext))
    }

    /// Part du solde de fin d'année `year` qui ne vient pas de la variation de
    /// l'année (hors solde de départ) : report des années précédentes depuis la date
    /// du solde, moins les entrées de l'année déjà comprises dans le solde de départ.
    /// Solde de fin d'année = solde de départ + ce report + `yearChangeSeconds`.
    static func carryInSeconds(
        year: Int,
        balanceDate: Date? = nil,
        in modelContext: ModelContext,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> Int {
        let balance = try balanceSeconds(
            atEndOfYear: year, initialSeconds: 0, balanceDate: balanceDate,
            in: modelContext, now: now, calendar: calendar
        )
        return balance - (try yearChangeSeconds(year: year, in: modelContext, now: now, calendar: calendar))
    }

    /// Variation du solde sur la seule année `year` (même fin de période que
    /// `balanceSeconds(atEndOfYear:)`).
    static func yearChangeSeconds(
        year: Int,
        in modelContext: ModelContext,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> Int {
        guard let startOfYear = calendar.date(from: DateComponents(year: year)),
              let end = countedEnd(forYear: year, now: now, calendar: calendar),
              end > startOfYear else { return 0 }
        return try entriesSeconds(from: startOfYear, to: end, in: modelContext)
    }

    /// Début du lendemain de `date`.
    private static func endOfDay(_ date: Date, calendar: Calendar) -> Date? {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date))
    }
}
