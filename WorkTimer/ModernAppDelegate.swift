import UIKit
import CloudKit
import BackgroundTasks
import SwiftData
import UserNotifications
import os.log

/// Garantit que BGTaskScheduler ne reçoit qu'une seule complétion, même si
/// l'expiration arrive pendant que l'opération asynchrone se termine.
private final class BackgroundTaskFinisher: @unchecked Sendable {
    private let lock = NSLock()
    private var didFinish = false

    func finish(_ task: BGTask, success: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !didFinish else { return false }
        didFinish = true
        task.setTaskCompleted(success: success)
        return true
    }
}

/// Sursis demandé à iOS, rendu une seule fois.
@MainActor
private final class BackgroundActivity {
    private var id = UIBackgroundTaskIdentifier.invalid

    func begin() {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

class ModernAppDelegate: NSObject, UIApplicationDelegate {

    private static let cleanupTaskID = "com.mytiempo.cleanup"
    static var cloudBackgroundServicesEnabled: Bool {
        #if DEBUG
        false
        #else
        true
        #endif
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil) -> Bool {
        registerBackgroundTasks()
        setupLocalNotifications()
        setupPushNotifications()
        checkFirstInstall()
        startWatchConnectivity()
        return true
    }

    // MARK: - Apple Watch

    /// Active WatchConnectivity dès le lancement, y compris en arrière-plan :
    /// un message de la montre réveille l'app sans créer de scène.
    /// Le container est créé avant, dans WorkTimerApp.init.
    @MainActor
    private func startWatchConnectivity() {
        guard let context = AppModelContainer.shared?.mainContext else { return }
        PhoneWatchConnectivity.shared.start(context: context)
    }

    // MARK: - Background Tasks

    /// SwiftData synchronise lui-même avec CloudKit : plus de tâche de fond « sync ».
    private func registerBackgroundTasks() {
        let cleanupRegistered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.cleanupTaskID,
            using: nil
        ) { [weak self] task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self?.handleCleanupTask(task: processingTask)
        }

        AppLogger.info(
            "Background tasks registered cleanup=\(cleanupRegistered)",
            category: AppLogger.general
        )
    }

    func scheduleBackgroundTasks() {
        scheduleCleanupTask()
    }

    /// La demande est asynchrone : on demande à iOS de ne pas suspendre l'app avant sa fin.
    private func submit(_ request: BGProcessingTaskRequest, name: String, category: OSLog) {
        Task { @MainActor in
            let activity = BackgroundActivity()
            activity.begin()
            do {
                try await BGTaskScheduler.shared.submitTaskRequest(request)
                AppLogger.info("Background \(name) task scheduled", category: category)
            } catch {
                AppLogger.error("Failed to schedule background \(name) task", category: category, error: error)
            }
            activity.end()
        }
    }

    private func scheduleCleanupTask() {
        let cleanupRequest = BGProcessingTaskRequest(identifier: Self.cleanupTaskID)
        cleanupRequest.earliestBeginDate = Date(timeIntervalSinceNow: 86400)
        cleanupRequest.requiresNetworkConnectivity = false

        submit(cleanupRequest, name: "cleanup", category: AppLogger.data)
    }

    private func handleCleanupTask(task: BGProcessingTask) {
        let finisher = BackgroundTaskFinisher()
        let cleanupTask = Task {
            do {
                try await ModernCloudService.shared.cleanupGhostEntries()
                guard finisher.finish(task, success: true) else { return }
                AppLogger.info("Background cleanup completed", category: AppLogger.data)
                scheduleCleanupTask()
            } catch {
                guard finisher.finish(task, success: false) else { return }
                AppLogger.error("Background cleanup failed", category: AppLogger.data, error: error)
                scheduleCleanupTask()
            }
        }

        task.expirationHandler = { [weak self] in
            cleanupTask.cancel()
            guard finisher.finish(task, success: false) else { return }
            self?.scheduleCleanupTask()
        }
    }

    // MARK: - Setup

    /// Délégué et catégories des rappels, avant la fin du lancement : une action
    /// touchée dans une notification peut lancer l'app en arrière-plan.
    private func setupLocalNotifications() {
        UNUserNotificationCenter.current().delegate = self
        ReminderNotificationAction.registerCategories()
    }

    private func setupPushNotifications() {
        guard Self.cloudBackgroundServicesEnabled else {
            AppLogger.debug("Remote CloudKit notifications disabled in DEBUG", category: AppLogger.cloudKit)
            return
        }

        // Enregistrement silencieux pour les push CloudKit (ne demande pas la permission utilisateur).
        // La permission pour les notifications locales est demandée dans NotificationSettingsView,
        // au moment où l'utilisateur active les rappels.
        DispatchQueue.main.async {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    private func checkFirstInstall() {
        let keychain = KeychainHelper.shared
        let isFirstInstall = keychain.retrieve(for: "isFirstInstall") == nil

        if isFirstInstall {
            keychain.save("true", for: "isFirstInstall")
            UserDefaults.standard.set(false, forKey: "hasCompletedFirstSync")
        }
    }

    // MARK: - Push Notifications

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        AppLogger.error("Failed to register for remote notifications", category: AppLogger.general, error: error)
    }

    /// Les push CloudKit sont traités par SwiftData lui-même : l'app n'a
    /// aucun abonnement propre à gérer ici.
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable : Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        completionHandler(.noData)
    }
}

// MARK: - Notifications locales

extension ModernAppDelegate: UNUserNotificationCenterDelegate {
    /// Boutons « Pointer l'arrivée » et « Pointer le départ » des rappels : même
    /// chemin que le widget Chrono (`TimerIntentHandler`). Les actions n'ont pas
    /// l'option `.foreground` : l'app est réveillée en arrière-plan, sans s'ouvrir.
    /// Un simple toucher sur la notification ouvre l'app, comme avant.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let actionIdentifier = response.actionIdentifier
        let sessionStart = ReminderNotificationAction.sessionStart(from: response.notification.request.content.userInfo)
        await ReminderNotificationAction.handle(actionIdentifier: actionIdentifier, sessionStart: sessionStart)
    }
}
