//
//  WorkDayRemoteChangeObserver.swift
//  WorkTimer
//
//  Écoute les imports iCloud (CloudKit) pour que les journées saisies sur un
//  autre appareil rapprochent le solde du jour et rafraîchissent les écrans,
//  le widget, la montre et Siri sans attendre un retour au premier plan.
//

import Foundation
import SwiftData
import CoreData

@MainActor
final class WorkDayRemoteChangeObserver {
    static let shared = WorkDayRemoteChangeObserver()

    /// Auteur des transactions enregistrées par l'app. Les imports iCloud ont
    /// un autre auteur : c'est ce qui distingue nos propres sauvegardes, qui
    /// déclenchent aussi la notification de changement du magasin.
    static let localAuthor = "WorkTimer.app"
    /// Jours relus quand les dates touchées ne sont pas connues
    /// (suppression reçue, historique illisible, premier passage).
    static let fallbackWindowDays = 60
    /// Au-delà, les entrées ne sont pas relues une à une : on rapproche la fenêtre récente.
    static let maxTrackedEntries = 200
    /// Nombre de reports tant que le contexte principal a des modifications en attente.
    private static let maxDeferrals = 5

    private let debounce: Duration
    private let defaults: UserDefaults
    private let tokenKey = "workDayHistory.lastToken"
    private var calendar: Calendar

    private var container: ModelContainer?
    private var observers: [NSObjectProtocol] = []
    private var pendingTask: Task<Void, Never>?
    private var pendingDates = Set<Date>()
    private var deferrals = 0

    init(
        debounce: Duration = .seconds(1),
        defaults: UserDefaults = .standard,
        calendar: Calendar = .current
    ) {
        self.debounce = debounce
        self.defaults = defaults
        self.calendar = calendar
    }

    // MARK: - Cycle de vie

    /// À appeler une fois, au lancement, seulement quand CloudKit est actif.
    func start(container: ModelContainer) {
        guard self.container == nil else { return }
        self.container = container
        container.mainContext.author = Self.localAuthor

        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .NSPersistentStoreRemoteChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleProcessing() }
        })
        observers.append(center.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // Seule la fin d'un import réussi nous intéresse (pas l'export ni la configuration).
            guard let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.type == .import,
                  event.endDate != nil,
                  event.succeeded
            else { return }
            MainActor.assumeIsolated { self?.scheduleProcessing() }
        })

        // Imports arrivés pendant que l'app n'observait pas (lancement en arrière-plan).
        scheduleProcessing()
        AppLogger.info("Observation des imports iCloud démarrée", category: AppLogger.cloudKit)
    }

    /// Regroupe les rafales de notifications (un import en émet plusieurs).
    private func scheduleProcessing(after delay: Duration? = nil) {
        pendingTask?.cancel()
        let wait = delay ?? debounce
        pendingTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            self?.processPendingChanges()
        }
    }

    // MARK: - Traitement

    /// Lit les transactions reçues depuis le dernier passage, rapproche le solde
    /// des dates touchées, puis laisse WorkDayRepository invalider les stats,
    /// rafraîchir Siri, le widget et la montre et publier `.workDaysDidChange`.
    /// Interne pour les tests.
    func processPendingChanges() {
        guard let container else { return }
        let context = container.mainContext

        pendingDates.formUnion(remoteChangedDates(in: context))
        guard !pendingDates.isEmpty else { return }

        // Une saisie est en cours d'enregistrement : on repasse un peu plus tard
        // pour ne pas enregistrer ses modifications à sa place.
        if context.hasChanges && deferrals < Self.maxDeferrals {
            deferrals += 1
            scheduleProcessing(after: .seconds(3))
            return
        }

        deferrals = 0
        let dates = Array(pendingDates)
        pendingDates.removeAll()
        WorkDayRepository(modelContext: context, calendar: calendar)
            .reconcileExternalChanges(on: dates)
    }

    /// Dates touchées par des transactions qui ne viennent pas de l'app.
    /// Vide si seules nos propres sauvegardes ont changé le magasin.
    private func remoteChangedDates(in context: ModelContext) -> Set<Date> {
        let lastToken = loadToken()
        var descriptor = HistoryDescriptor<DefaultHistoryTransaction>()
        if let lastToken {
            descriptor.predicate = #Predicate { $0.token > lastToken }
        } else {
            // Aucun repère : on ne relit pas tout l'historique, seulement le dernier jour.
            let since = calendar.date(byAdding: .day, value: -1, to: Date()) ?? Date()
            descriptor.predicate = #Predicate { $0.timestamp > since }
        }

        let transactions: [DefaultHistoryTransaction]
        do {
            transactions = try context.fetchHistory(descriptor)
        } catch {
            // Repère expiré ou historique indisponible : on repart de la fenêtre récente.
            AppLogger.warning("Historique iCloud illisible, rapprochement des \(Self.fallbackWindowDays) derniers jours", category: AppLogger.cloudKit)
            defaults.removeObject(forKey: tokenKey)
            return recentWindow()
        }

        if let newest = transactions.map(\.token).max() {
            saveToken(newest)
        }

        var dates = Set<Date>()
        var changedIDs = Set<PersistentIdentifier>()
        // Sans repère, des imports ont pu arriver avant : la fenêtre récente est relue.
        var needsWindow = lastToken == nil

        for transaction in transactions where transaction.author != Self.localAuthor {
            for change in transaction.changes {
                switch change {
                case .insert(let insert as DefaultHistoryInsert<WorkDay>):
                    changedIDs.insert(insert.changedPersistentIdentifier)
                case .update(let update as DefaultHistoryUpdate<WorkDay>):
                    changedIDs.insert(update.changedPersistentIdentifier)
                    // L'ancienne date d'une entrée déplacée n'est pas connue.
                    if update.updatedAttributes.contains(where: { ($0 as AnyKeyPath) == (\WorkDay.date as AnyKeyPath) }) {
                        needsWindow = true
                    }
                case .delete(let delete as DefaultHistoryDelete<WorkDay>):
                    // La date d'une entrée supprimée n'est pas conservée dans l'historique.
                    if let date = delete.tombstone[\WorkDay.date] as? Date {
                        dates.insert(date)
                    } else {
                        needsWindow = true
                    }
                default:
                    break
                }
            }
        }

        if changedIDs.count > Self.maxTrackedEntries {
            needsWindow = true
        } else {
            for id in changedIDs {
                var fetch = FetchDescriptor<WorkDay>(predicate: #Predicate { $0.persistentModelID == id })
                fetch.fetchLimit = 1
                fetch.propertiesToFetch = [\.date]
                if let day = try? context.fetch(fetch).first {
                    dates.insert(day.date)
                }
            }
        }

        if needsWindow {
            dates.formUnion(recentWindow())
        }
        return dates
    }

    /// Les `fallbackWindowDays` derniers jours, aujourd'hui compris.
    private func recentWindow() -> Set<Date> {
        let today = calendar.startOfDay(for: Date())
        return Set((0..<Self.fallbackWindowDays).compactMap {
            calendar.date(byAdding: .day, value: -$0, to: today)
        })
    }

    // MARK: - Repère d'historique

    private func loadToken() -> DefaultHistoryToken? {
        guard let data = defaults.data(forKey: tokenKey) else { return nil }
        return try? JSONDecoder().decode(DefaultHistoryToken.self, from: data)
    }

    private func saveToken(_ token: DefaultHistoryToken) {
        guard let data = try? JSONEncoder().encode(token) else { return }
        defaults.set(data, forKey: tokenKey)
    }

    // MARK: - Tests

    /// Branche l'observateur sur un conteneur sans écouter les notifications.
    func attachForTesting(container: ModelContainer) {
        self.container = container
        container.mainContext.author = Self.localAuthor
    }
}
