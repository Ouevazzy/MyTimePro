import Foundation
import StoreKit

@MainActor
@Observable
final class StoreManager {
    static let shared = StoreManager()

    /// Loading state of the App Store products, so the paywall can distinguish
    /// "still loading" from "failed to load" and offer a retry path.
    enum ProductsState {
        case loading
        case loaded
        case failed
    }

    /// Outcome of a purchase attempt, surfaced to the UI so pending purchases
    /// (e.g. Ask to Buy / SCA approval) get explicit feedback instead of looking
    /// like a silent failure.
    enum PurchaseOutcome {
        case success
        case pending
        case cancelled
        case verificationFailed
    }

    private(set) var isPro = false
    private(set) var activeProductID: String? = nil
    private(set) var products: [Product] = []
    private(set) var productsState: ProductsState = .loading
    /// Vrai si ce compte Apple peut encore bénéficier de l'offre d'essai du groupe.
    private(set) var isEligibleForTrial = false

    static let monthlyID  = "com.worktimer.pro.subscription.monthly"
    static let annualID   = "com.worktimer.pro.annual"
    static let lifetimeID = "com.worktimer.pro.lifetime"

    private let allIDs = [StoreManager.monthlyID, StoreManager.annualID, StoreManager.lifetimeID]
    private var transactionListener: Task<Void, Never>?
    /// Première lecture des droits de ce processus, lancée par `init`.
    @ObservationIgnored private var initialEntitlementCheck: Task<Void, Never>?

    /// Dernier statut Pro vérifié sur cet appareil.
    static let lastKnownProKey = "storeLastKnownIsPro"

    /// Statut de départ, avant la vérification des droits : sans lui, une app lancée
    /// en arrière-plan (action de rappel, montre) se croit gratuite et replanifie
    /// les rappels sans les fériés. La vérification qui suit peut le retirer.
    static func lastKnownProStatus(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: lastKnownProKey)
    }

    /// Vrai si un statut a déjà été vérifié sur cet appareil, même gratuit. Faux après
    /// une mise à jour depuis une version sans cache, ou une réinstallation.
    static func hasRememberedProStatus(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: lastKnownProKey) != nil
    }

    private static let isTestProcess =
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || ProcessInfo.processInfo.arguments.contains("UI_TESTING")

    static func rememberProStatus(_ isPro: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(isPro, forKey: lastKnownProKey)
    }

    private init() {
        isPro = Self.lastKnownProStatus()

        #if DEBUG
        applyDebugProUnlockIfRequested()
        #endif

        transactionListener = Task { [weak self] in
            for await result in Transaction.updates {
                await self?.handle(result)
            }
        }
        // Droits d'abord : ils sont lus sur l'appareil, les produits viennent du réseau.
        let entitlementCheck = Task { await self.refreshPurchaseStatus() }
        initialEntitlementCheck = entitlementCheck
        Task {
            await entitlementCheck.value
            await loadProducts()
        }
    }

    /// Attend la première lecture des droits si aucun statut n'a encore été vérifié sur
    /// l'appareil : sans cela, une replanification en arrière-plan partirait du « gratuit »
    /// par défaut et garderait les rappels des fériés. Avec un statut en cache, rend la main
    /// tout de suite ; la lecture est locale (pas de réseau) et ne replanifie qu'en tâche
    /// séparée, donc rien ne peut l'attendre en retour.
    func waitForInitialStatusIfUnknown() async {
        guard !Self.hasRememberedProStatus() else { return }
        await initialEntitlementCheck?.value
    }


    func loadProducts() async {
        #if DEBUG
        guard !isDebugProUnlockRequested else {
            productsState = .loaded
            return
        }
        #endif

        productsState = .loading
        do {
            let fetched = try await Product.products(for: allIDs)
            products = fetched.sorted {
                (allIDs.firstIndex(of: $0.id) ?? 0) < (allIDs.firstIndex(of: $1.id) ?? 0)
            }
            // Une liste vide (IDs inconnus, config StoreKit absente) est un échec
            // du point de vue de l'utilisateur : rien à acheter.
            productsState = fetched.isEmpty ? .failed : .loaded
            await refreshTrialEligibility()
        } catch {
            productsState = .failed
            AppLogger.error("StoreKit: chargement produits échoué", category: AppLogger.data, error: error)
        }
    }

    @discardableResult
    func purchase(_ product: Product) async throws -> PurchaseOutcome {
        let result = try await product.purchase()
        switch result {
        case .success(let verification):
            return await handle(verification) ? .success : .verificationFailed
        case .pending:
            return .pending
        case .userCancelled:
            return .cancelled
        @unknown default:
            return .cancelled
        }
    }

    enum RestoreResult {
        case restored, noPurchase, failed(String)
    }

    @discardableResult
    func restorePurchases() async -> RestoreResult {
        do {
            try await AppStore.sync()
            await refreshPurchaseStatus()
            return isPro ? .restored : .noPurchase
        } catch {
            AppLogger.error("StoreKit: restauration échouée", category: AppLogger.data, error: error)
            return .failed(error.localizedDescription)
        }
    }

    /// Termine l'achat issu d'un code. Faux si Apple ne l'a pas vérifié.
    func completeRedemption(_ result: VerificationResult<Transaction>) async -> Bool {
        await handle(result)
    }

    func refreshPurchaseStatus() async {
        #if DEBUG
        guard !isDebugProUnlockRequested else {
            applyDebugProUnlockIfRequested()
            return
        }
        #endif

        var hasPro = false
        var foundID: String? = nil
        for await result in Transaction.currentEntitlements {
            if case .verified(let tx) = result, allIDs.contains(tx.productID) {
                hasPro = true
                foundID = tx.productID
                if tx.productID == StoreManager.lifetimeID {
                    break
                }
            }
        }
        // Pendant les tests, les achats StoreKit fictifs ne doivent pas laisser un
        // statut Pro en cache aux processus suivants du simulateur.
        if !Self.isTestProcess { Self.rememberProStatus(hasPro) }
        activeProductID = foundID
        if isPro != hasPro {
            isPro = hasPro
            // Les rappels sautent les fériés seulement en Pro.
            NotificationService.shared.scheduleNotifications()
        }
        await refreshTrialEligibility()
    }

    /// L'éligibilité vaut pour tout le groupe d'abonnements.
    private func refreshTrialEligibility() async {
        let subscription = products.compactMap(\.subscription).first { $0.introductoryOffer?.paymentMode == .freeTrial }
        isEligibleForTrial = await subscription?.isEligibleForIntroOffer ?? false
    }

    /// Durée de l'essai gratuit de ce produit dans la langue de l'app (« 14 jours »),
    /// nil s'il n'y en a pas ou si le compte l'a déjà utilisé.
    func trialDuration(for product: Product) -> String? {
        guard isEligibleForTrial,
              let offer = product.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        return Self.duration(value: offer.period.value * offer.periodCount, unit: offer.period.unit)
    }

    static func duration(value: Int, unit: Product.SubscriptionPeriod.Unit, locale: Locale = .current) -> String? {
        var components = DateComponents()
        let units: NSCalendar.Unit
        switch unit {
        case .day: components.day = value; units = .day
        case .week: components.day = value * 7; units = .day
        case .month: components.month = value; units = .month
        case .year: components.year = value; units = .year
        @unknown default: return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.allowedUnits = units
        formatter.unitsStyle = .full
        return formatter.string(from: components)
    }

    @discardableResult
    private func handle(_ result: VerificationResult<Transaction>) async -> Bool {
        guard case .verified(let transaction) = result else {
            AppLogger.warning("StoreKit: transaction non vérifiée ignorée", category: AppLogger.data)
            return false
        }
        await refreshPurchaseStatus()
        await transaction.finish()
        return true
    }

    #if DEBUG
    private var isDebugProUnlockRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-WorkTimerDebugProUnlocked")
    }

    private func applyDebugProUnlockIfRequested() {
        guard isDebugProUnlockRequested else { return }
        isPro = true
        activeProductID = "debug.pro"
    }
    #endif
}
