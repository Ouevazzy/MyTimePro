//
//  VacationLedger.swift
//  WorkTimer
//
//  Solde des congés année par année, cumulé en un seul passage,
//  à partir de réglages figés (utilisables hors du fil principal).
//

import Foundation

/// Réglages de congés copiés une fois, puis passés tels quels aux calculs
/// faits ailleurs, par exemple dans l'acteur d'export : ils ne lisent plus
/// `UserSettings` pendant qu'iCloud peut le modifier.
struct VacationSettingsSnapshot: Sendable, Equatable {
    let startYear: Int
    let initialDays: Double
    let annualDays: Double

    /// Lit `UserSettings` : à appeler sur le fil principal.
    static func current(calendar: Calendar = .current) -> VacationSettingsSnapshot {
        let settings = UserSettings.shared
        return VacationSettingsSnapshot(
            startYear: calendar.component(.year, from: settings.vacationStartDate),
            initialDays: settings.initialVacationDays,
            annualDays: Double(settings.annualVacationDays)
        )
    }
}

/// Mêmes règles que `VacationCalculations.remainingStats` : solde initial l'année
/// de début (sans droits), puis report = max(0, report + droits - congés pris).
/// Les congés sont regroupés par année une seule fois, au lieu d'être relus
/// pour chaque année précédente.
struct VacationLedger {
    struct Year: Equatable {
        let year: Int
        let isStartYear: Bool
        let carryIn: Double
        let entitlement: Double
        let used: Double
        let remaining: Double
    }

    let settings: VacationSettingsSnapshot
    private let usedByYear: [Int: Double]

    init(workDays: [WorkDay], settings: VacationSettingsSnapshot, calendar: Calendar = .current) {
        var usedDays: [Int: Double] = [:]
        for day in workDays where !day.isDeleted {
            let days: Double
            switch day.type {
            case .vacation: days = 1
            case .halfDayVacation: days = 0.5
            default: continue
            }
            usedDays[calendar.component(.year, from: day.date), default: 0] += days
        }
        self.settings = settings
        usedByYear = usedDays
    }

    /// Jours de congé pris dans l'année (demi-journées comptées 0,5).
    func used(in year: Int) -> Double {
        usedByYear[year] ?? 0
    }

    /// Solde de chaque année de l'intervalle, report cumulé d'une année à l'autre.
    func years(_ range: ClosedRange<Int>) -> [Year] {
        var carry = settings.initialDays
        // Report d'entrée de la première année demandée.
        if range.lowerBound > settings.startYear {
            for year in settings.startYear..<range.lowerBound {
                carry = entry(for: year, carryIn: carry).remaining
            }
        }

        var result: [Year] = []
        for year in range {
            // Jusqu'à l'année de début incluse, le report est le solde initial.
            let entry = entry(for: year, carryIn: year <= settings.startYear ? settings.initialDays : carry)
            result.append(entry)
            carry = entry.remaining
        }
        return result
    }

    /// Solde d'une seule année.
    func stats(for year: Int) -> Year {
        years(year...year)[0]
    }

    private func entry(for year: Int, carryIn: Double) -> Year {
        let entitlement = year > settings.startYear ? settings.annualDays : 0
        let usedDays = self.used(in: year)
        return Year(
            year: year,
            isStartYear: year == settings.startYear,
            carryIn: carryIn,
            entitlement: entitlement,
            used: usedDays,
            remaining: max(0, carryIn + entitlement - usedDays)
        )
    }
}
