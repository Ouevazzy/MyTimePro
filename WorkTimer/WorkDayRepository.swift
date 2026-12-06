//
//  WorkDayRepository.swift
//  WorkTimer
//
//  Point d'écriture unique des journées : rapprochement du solde des dates
//  touchées, sauvegarde (annulée en cas d'erreur), invalidation des stats,
//  rafraîchissement de Siri, du widget et de la montre, puis publication de
//  `.workDaysDidChange` pour les écrans ouverts.
//

import Foundation
import SwiftData

extension Notification.Name {
    /// Publiée sur le MainActor après chaque enregistrement ou suppression de
    /// journées, local ou reçu d'iCloud. `userInfo[WorkDayRepository.datesUserInfoKey]`
    /// contient les dates touchées (`[Date]`, début de journée) quand elles sont connues ;
    /// absent = tout peut avoir changé (recalcul global, réinitialisation).
    /// Les écrans s'en servent pour relire leurs données : la réception ne doit
    /// jamais déclencher d'écriture, sinon la notification serait republiée en boucle.
    static let workDaysDidChange = Notification.Name("workDaysDidChange")
}

@MainActor
struct WorkDayRepository {
    /// Clé de `userInfo` de `.workDaysDidChange` : `[Date]` des jours touchés.
    nonisolated static let datesUserInfoKey = "dates"

    let modelContext: ModelContext
    var calendar: Calendar = .current

    // MARK: - Écritures

    /// Enregistre les insertions et modifications déjà appliquées au contexte.
    /// - Parameter dates: toutes les dates touchées, y compris l'ancienne date
    ///   d'une entrée déplacée, pour que le solde de chaque jour reste porté
    ///   par une seule entrée.
    /// En cas d'erreur, le contexte est remis à son état enregistré et l'erreur relancée.
    func save(touching dates: [Date]) throws {
        let days = normalized(dates)
        do {
            _ = try WorkDay.reconcileDailyOvertime(in: modelContext, for: days, calendar: calendar)
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        publishChanges(on: days)
    }

    /// Supprime une entrée puis enregistre (rapprochement de sa date compris).
    func delete(_ workDay: WorkDay) throws {
        try delete([workDay])
    }

    /// Supprime plusieurs entrées puis enregistre en une seule fois.
    func delete(_ workDays: [WorkDay]) throws {
        guard !workDays.isEmpty else { return }
        // Dates lues avant la suppression.
        let dates = workDays.map(\.date)
        for workDay in workDays {
            modelContext.delete(workDay)
        }
        try save(touching: dates)
    }

    /// Recalcule les soldes avec les horaires courants (Réglages, Diagnostic),
    /// puis publie le changement.
    /// - Parameter year: limite le recalcul à une année ; `nil` = tout l'historique.
    @discardableResult
    func recalculateOvertime(year: Int? = nil) throws -> WorkDay.OvertimeRecalculation {
        let result = try WorkDay.recalculateOvertime(in: modelContext, year: year, calendar: calendar)
        publishChanges()
        return result
    }

    /// Après un import iCloud : redistribue le solde des dates reçues, sans le
    /// recalculer avec les horaires de cet appareil (voir
    /// `WorkDay.reconcileImportedDailyOvertime`), et n'enregistre que si un solde a changé. L'enregistrement est fait par l'app elle-même : il
    /// ne relance donc pas l'observateur des imports (voir WorkDayRemoteChangeObserver).
    /// Si le contexte contient des modifications locales non enregistrées, on ne les
    /// enregistre pas à la place de leur écran : seul l'affichage est rafraîchi.
    func reconcileExternalChanges(on dates: [Date]) {
        let days = normalized(dates)
        guard !days.isEmpty else { return }

        if modelContext.hasChanges {
            AppLogger.warning("Import iCloud : modifications locales en attente, solde non rapproché", category: AppLogger.data)
        } else {
            do {
                let changed = try WorkDay.reconcileImportedDailyOvertime(in: modelContext, for: days, calendar: calendar)
                if changed > 0 {
                    try modelContext.save()
                    AppLogger.info("Import iCloud : \(changed) solde(s) journalier(s) rapproché(s)", category: AppLogger.data)
                }
            } catch {
                modelContext.rollback()
                AppLogger.error("Import iCloud : échec du rapprochement des soldes", category: AppLogger.data, error: error)
            }
        }
        // Une suppression ou un déplacement reçu peut toucher un mois hors des dates
        // connues : tout le cache des stats est vidé, les imports restant rares.
        StatsCache.shared.invalidateAll()
        publishChanges(on: days)
    }

    // MARK: - Publication

    /// Invalide les stats, rafraîchit Siri, le widget et la montre, puis publie
    /// `.workDaysDidChange`. À appeler directement après une sauvegarde faite
    /// ailleurs (réinitialisation, migration au lancement).
    /// - Parameter dates: jours touchés ; `nil` = tout le cache est vidé.
    func publishChanges(on dates: [Date]? = nil) {
        if let dates {
            StatsCache.shared.onWorkDaysChanged(on: dates)
        } else {
            StatsCache.shared.invalidateAll()
        }
        SiriSummaryCacheService(calendar: calendar).refresh(using: modelContext)

        let userInfo: [AnyHashable: Any]? = dates.map { [Self.datesUserInfoKey: normalized($0)] }
        NotificationCenter.default.post(name: .workDaysDidChange, object: nil, userInfo: userInfo)
    }

    // MARK: - Helpers

    /// Débuts de journée, sans doublon, triés.
    private func normalized(_ dates: [Date]) -> [Date] {
        Set(dates.map { calendar.startOfDay(for: $0) }).sorted()
    }
}
