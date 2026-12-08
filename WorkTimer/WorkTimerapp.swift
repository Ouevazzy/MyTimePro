import SwiftUI
import SwiftData
import CloudKit
import TipKit
import UIKit

@main
struct WorkTimerApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: ModernAppDelegate
    private let cloudService = ModernCloudService.shared
    @State private var initialSetupComplete = false
    @Environment(\.scenePhase) var scenePhase
    @State private var firstLaunchManager = FirstLaunchManager()
    // Variable pour stocker le container une fois qu'il est créé
    let container: ModelContainer
    private let isCloudKitEnabled: Bool
    /// Aucune base n'a pu être ouverte : écran d'erreur plutôt qu'un plantage à chaque lancement.
    private let isStoreUnavailable: Bool
    private static let disablesAnimationsForUITests = ProcessInfo.processInfo.arguments.contains("UI_TESTING")

    init() {
        let isUITesting = ProcessInfo.processInfo.arguments.contains("UI_TESTING")
        let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || isUITesting

        if isUITesting {
            UserDefaults.standard.set(0, forKey: "selectedTab")
            // Tests d'interface : sans animations, chaque geste n'attend plus la fin
            // d'une transition avant que l'app soit au repos (feuilles, navigation).
            UIView.setAnimationsEnabled(false)
        }

        UserDefaults.standard.set(false, forKey: "com.apple.CoreData.CloudKitDebug")
        UserDefaults.standard.set(false, forKey: "com.apple.CoreData.Logging.stderr")
        UserDefaults.standard.set(0, forKey: "com.apple.CoreData.SQLDebug")

        let schema = Schema([WorkDay.self])
        var cloudEnabled = false
        /// La build voulait CloudKit : un repli local doit alors être signalé à l'écran.
        var cloudRequested = false
        var storeUnavailable = false

        do {
            #if DEBUG
            AppLogger.debug("Mode DEBUG : CloudKit désactivé", category: AppLogger.cloudKit)
            let modelConfig = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: isRunningTests,
                allowsSave: true,
                cloudKitDatabase: .none
            )
            #else
            AppLogger.info("Mode RELEASE : CloudKit activé", category: AppLogger.cloudKit)
            let modelConfig = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: false,
                allowsSave: true,
                cloudKitDatabase: .private("iCloud.jordan-payez.MyTimePro")
            )
            cloudEnabled = true
            cloudRequested = true
            #endif

            container = try ModelContainer(
                for: schema,
                migrationPlan: WorkDayMigrationPlan.self,
                configurations: modelConfig
            )
            container.mainContext.autosaveEnabled = false
            AppLogger.info("ModelContainer initialisé avec succès", category: AppLogger.data)

        } catch {
            AppLogger.error("Failed to initialize ModelContainer", category: AppLogger.data, error: error)
            cloudEnabled = false
            do {
                let fallbackConfig = ModelConfiguration(
                    schema: Schema([WorkDay.self]),
                    isStoredInMemoryOnly: isRunningTests,
                    allowsSave: true,
                    cloudKitDatabase: .none
                )
                container = try ModelContainer(
                    for: Schema([WorkDay.self]),
                    migrationPlan: WorkDayMigrationPlan.self,
                    configurations: fallbackConfig
                )
                container.mainContext.autosaveEnabled = false
                AppLogger.warning("ModelContainer de secours initialisé (sans CloudKit)", category: AppLogger.data)
            } catch {
                // Même la base locale ne s'ouvre pas (migration impossible, fichier abîmé).
                // Le fichier reste intact sur le disque. Un conteneur vide en mémoire laisse
                // l'app démarrer sur un écran d'erreur ; il n'est confié à aucun autre service.
                AppLogger.error("Base locale impossible à ouvrir", category: AppLogger.data, error: error)
                do {
                    container = try ModelContainer(
                        for: schema,
                        configurations: ModelConfiguration(
                            schema: schema,
                            isStoredInMemoryOnly: true,
                            allowsSave: false,
                            cloudKitDatabase: .none
                        )
                    )
                    storeUnavailable = true
                } catch {
                    fatalError("Could not initialize ModelContainer: \(error)")
                }
            }
        }

        isCloudKitEnabled = cloudEnabled
        isStoreUnavailable = storeUnavailable
        // Sans base réelle, montre, intentions et rappels se replient comme sans conteneur.
        AppModelContainer.shared = storeUnavailable ? nil : container
        if !storeUnavailable {
            // Date d'engagement jamais réglée : enregistrée une fois, d'après les
            // journées déjà saisies (voir UserSettings.seedVacationStartYear). Ici,
            // pour passer aussi par les lancements en arrière-plan ; l'accès à
            // UserSettings.shared crée le singleton, donc loadFromiCloud a déjà lu iCloud.
            UserSettings.shared.seedVacationStartDateIfMissing(using: container.mainContext)
        }
        if cloudRequested && !cloudEnabled && !storeUnavailable {
            ModernCloudService.shared.markLocalFallback()
        }
        if storeUnavailable && !isRunningTests {
            // Échec peut-être passager (fichier protégé avant le premier déverrouillage).
            Task { @MainActor in StoreRecovery.start() }
        }

        // Imports iCloud : rapprochement du solde et rafraîchissement des écrans.
        // Démarré tôt pour que nos propres écritures du lancement portent déjà
        // l'auteur de l'app. Jamais en tests ni dans les aperçus.
        let isPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        if cloudEnabled && !isRunningTests && !isPreview {
            WorkDayRemoteChangeObserver.shared.start(container: container)
        }
    }
    
    var body: some Scene {
        WindowGroup {
            Group {
                if isStoreUnavailable {
                    StoreUnavailableView()
                } else {
                    appContent
                }
            }
            .transaction { transaction in
                // Même règle côté SwiftUI : aucune animation pendant les tests d'interface.
                guard Self.disablesAnimationsForUITests else { return }
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

    private var appContent: some View {
        ContentView()
            .modelContainer(container)
            .environment(cloudService)
            .task {
                // Différer les initialisations lourdes APRÈS le premier frame (Apple: cible 400ms)
                guard !initialSetupComplete else { return }
                initialSetupComplete = true

                // 🧹 Nettoyage des entrées fantômes (0h00) au lancement
                cleanupGhostEntries()
                reconcileDailyOvertime()
                configureTips()
                SiriSummaryCacheService().refresh(using: container.mainContext)
                SiriShortcutsHelper.shared.refreshAppShortcutParametersIfNeeded()
                NotificationService.shared.refreshForgottenTimerReminder()

                // Service cloud — initialisé après le rendu
                AppLogger.info("Configuration initiale du service cloud", category: AppLogger.cloudKit)
                cloudService.setModelContext(container.mainContext)
                #if DEBUG
                AppLogger.debug("Mode DEBUG : CloudKit désactivé", category: AppLogger.cloudKit)
                #else
                if isCloudKitEnabled {
                    cloudService.initialize()
                } else {
                    AppLogger.warning("ModelContainer sans CloudKit — sync désactivée", category: AppLogger.cloudKit)
                }
                #endif
            }
            .sheet(isPresented: $firstLaunchManager.showFirstSyncInfo) {
                FirstSyncInfoView(isPresented: $firstLaunchManager.showFirstSyncInfo)
                    .onDisappear {
                        firstLaunchManager.markFirstSyncCompleted()
                    }
            }
            .onChange(of: scenePhase) { _, newPhase in
                switch newPhase {
                case .active:
                    NotificationService.shared.clearBadge()
                    // Une expiration (essai, abonnement) n'émet aucune transaction.
                    Task { await StoreManager.shared.refreshPurchaseStatus() }
                    SiriSummaryCacheService().refresh(using: container.mainContext)
                case .background:
                    // ⚠️ PAS de save automatique au background.
                    // Le mainContext a autosave=false pour éviter les entrées fantômes.
                    // Toute sauvegarde est faite explicitement (saveWorkDay, deleteWorkDay, etc.)
                    appDelegate.scheduleBackgroundTasks()
                default:
                    break
                }
            }
    }
    
    /// Supprime les entrées fantômes : WorkDay de type travail avec 0h et sans horaires
    private func cleanupGhostEntries() {
        do {
            let count = try WorkDay.deleteGhostEntries(in: container.mainContext)
            if count > 0 {
                AppLogger.info("\(count) entrée(s) fantôme(s) supprimée(s)", category: AppLogger.data)
            }
        } catch {
            AppLogger.error("Échec nettoyage entrées fantômes", category: AppLogger.data, error: error)
        }
    }

    /// Migration de données idempotente : les versions précédentes déduisaient
    /// la cible quotidienne pour chaque entrée d'une même date.
    /// Lancée une seule fois par version des règles du solde : un appareil resté sur
    /// une ancienne version réécrit les jours mixtes selon ses propres règles, et une
    /// réconciliation à chaque lancement renverrait ces jours dans iCloud en boucle.
    /// Les dates modifiées restent réconciliées à chaque enregistrement.
    private func reconcileDailyOvertime() {
        let versionKey = "dailyOvertimeRulesVersion"
        let rulesVersion = WorkTimeCalculations.dailyOvertimeRulesVersion
        guard UserDefaults.standard.integer(forKey: versionKey) < rulesVersion else { return }

        do {
            let count = try WorkDay.reconcileAllDailyOvertime(in: container.mainContext)
            if count > 0 {
                try container.mainContext.save()
                WorkDayRepository(modelContext: container.mainContext).publishChanges()
                AppLogger.info("\(count) solde(s) journalier(s) réconcilié(s)", category: AppLogger.data)
            }
            UserDefaults.standard.set(rulesVersion, forKey: versionKey)
        } catch {
            container.mainContext.rollback()
            AppLogger.error("Échec réconciliation des soldes journaliers", category: AppLogger.data, error: error)
        }
    }

    private func configureTips() {
        do {
            try Tips.configure()
            if ProcessInfo.processInfo.arguments.contains("UI_TESTING") {
                Tips.hideAllTipsForTesting()
            }
        } catch {
            AppLogger.error("TipKit configuration failed", category: AppLogger.ui, error: error)
        }
    }
}

/// Écran minimal quand la base n'a pas pu être ouverte (voir `WorkTimerApp.init`).
private struct StoreUnavailableView: View {
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ContentUnavailableView {
            Label("error.store.title".localized, systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text("error.store.message".localized)
        }
        .onChange(of: scenePhase) { _, newPhase in
            // Échec passager : la prochaine ouverture repart d'un vrai lancement.
            if newPhase == .background {
                StoreRecovery.terminateIfTransient()
            }
        }
    }
}

// MARK: - Base verrouillée au lancement

/// La base locale est protégée jusqu'au premier déverrouillage après un redémarrage.
/// Un réveil en arrière-plan avant ce moment (push iCloud, montre, tâche planifiée,
/// préchauffage) échoue donc à l'ouvrir, alors que le fichier est sain. Le conteneur
/// étant figé pour toute la vie du processus, on termine le processus tant qu'il est
/// en arrière-plan : le lancement suivant réessaie, au lieu de garder un faux écran
/// « base impossible à ouvrir » jusqu'à une fermeture forcée.
@MainActor
enum StoreRecovery {
    /// Vrai si l'ouverture a échoué alors que les données protégées étaient verrouillées.
    private(set) static var failedWhileProtected = false
    private static var observer: NSObjectProtocol?

    static func start() {
        let application = UIApplication.shared
        guard !application.isProtectedDataAvailable else {
            AppLogger.error("Base locale impossible à ouvrir (données accessibles)", category: AppLogger.data)
            return
        }
        failedWhileProtected = true
        AppLogger.warning("Base locale verrouillée : lancement avant le premier déverrouillage", category: AppLogger.data)

        if application.applicationState == .background {
            terminateIfTransient()
            return
        }
        // Lancement pas encore en arrière-plan : on attend le déverrouillage.
        observer = NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                if UIApplication.shared.applicationState == .background {
                    terminateIfTransient()
                }
            }
        }
    }

    /// Termine le processus si l'échec venait du verrouillage des données.
    /// À n'appeler que hors écran (arrière-plan) : rien n'est perdu, aucune
    /// écriture n'a pu avoir lieu sans base.
    static func terminateIfTransient() {
        guard failedWhileProtected else { return }
        AppLogger.info("Fin du processus : la base sera rouverte au prochain lancement", category: AppLogger.data)
        exit(0)
    }
}

// MARK: - Preview Support
#Preview {
    ContentView()
        .modelContainer(for: WorkDay.self, inMemory: true)
}
