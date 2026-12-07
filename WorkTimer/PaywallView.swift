import SwiftUI
import StoreKit

struct PaywallView: View {
    private var store: StoreManager { StoreManager.shared }
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID = StoreManager.annualID
    @State private var isPurchasing = false
    @State private var showOfferCodeRedemption = false
    @State private var showSuccess = false
    @State private var errorMessage: String?
    @State private var pendingMessage: String?
    /// Fonction que l'utilisateur voulait ouvrir (titre localisé), rappelée
    /// sous le titre. Sans elle, le paywall reste générique.
    private let feature: String?

    init(feature: String? = nil) {
        self.feature = feature
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DS.Spacing.xl) {
                    header
                    featuresList
                    planPicker
                    purchaseButton
                    trialTerms
                    redeemCodeButton
                    restoreButton
                    legalLinks
                    legalNote
                }
                .padding()
                .padding(.bottom, DS.Spacing.xl)
            }
            .dsScreenBackground(.blue)
            .navigationTitle("WorkTimer Pro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("paywall.close".localized) { dismiss() }.fontWeight(.medium)
                }
            }
            .overlay(alignment: .top) {
                if showSuccess {
                    ConfettiView().allowsHitTesting(false).ignoresSafeArea()
                }
            }
            .alert("paywall.error.title".localized, isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
            // Achat en attente d'approbation (« Demander à acheter », validation
            // bancaire) : feedback explicite au lieu d'un échec silencieux.
            .alert("paywall.purchase.pending.title".localized, isPresented: Binding(
                get: { pendingMessage != nil },
                set: { if !$0 { pendingMessage = nil } }
            )) {
                Button("OK") { pendingMessage = nil }
            } message: {
                Text(pendingMessage ?? "")
            }
            .offerCodeRedemption(options: [], isPresented: $showOfferCodeRedemption) { result in
                handleOfferCodeRedemption(result)
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: DS.Spacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: 22)
                    .fill(LinearGradient(
                        colors: [.orange, .yellow],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .frame(width: 80, height: 80)
                Image(systemName: "star.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(.white)
                    .accessibilityHidden(true)
            }
            .shadow(color: .orange.opacity(0.3), radius: 12, y: 6)

            Text("paywall.headline".localized)
                .font(.title.bold())

            Text(feature.map { "paywall.subtitle.feature".localized($0) } ?? "paywall.subtitle".localized)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, DS.Spacing.md)
    }

    // MARK: - Features list

    private var featuresList: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            PaywallFeatureRow(icon: "doc.fill", color: .green,
                              title: "paywall.feature.export.title".localized,
                              subtitle: "paywall.feature.export.subtitle".localized)
            PaywallFeatureRow(icon: "signature", color: .green,
                              title: "timesheet.title".localized,
                              subtitle: "paywall.feature.timesheet.subtitle".localized)
            PaywallFeatureRow(icon: "chart.bar.fill", color: .blue,
                              title: "paywall.feature.charts.title".localized,
                              subtitle: "paywall.feature.charts.subtitle".localized)
            PaywallFeatureRow(icon: "star.fill", color: .yellow,
                              title: "swissHolidays.title".localized,
                              subtitle: "paywall.feature.holidays.subtitle".localized)
            PaywallFeatureRow(icon: "checklist", color: .orange,
                              title: "entryCheck.title".localized,
                              subtitle: "paywall.feature.entryCheck.subtitle".localized)
            PaywallFeatureRow(icon: "mic.fill", color: .purple,
                              title: "paywall.feature.siri.title".localized,
                              subtitle: "paywall.feature.siri.subtitle".localized)
        }
        .padding()
        .dsContentSurface(cornerRadius: DS.Radius.card)
    }

    // MARK: - Plan picker

    private var planPicker: some View {
        VStack(spacing: DS.Spacing.sm) {
            switch store.productsState {
            case .loading:
                ProgressView("paywall.loading".localized)
                    .frame(maxWidth: .infinity)
                    .padding()

            case .failed:
                // Échec de chargement : message + bouton réessayer au lieu
                // d'un spinner infini.
                VStack(spacing: DS.Spacing.md) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.title2)
                        .foregroundStyle(.secondary)

                    Text("paywall.error.loadFailed".localized)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    Button("paywall.retry".localized) {
                        Task { await store.loadProducts() }
                    }
                    .buttonStyle(.glass)
                }
                .frame(maxWidth: .infinity)
                .padding()

            case .loaded:
                ForEach(store.products, id: \.id) { product in
                    PlanCard(
                        product: product,
                        isSelected: selectedID == product.id,
                        badge: planBadge(for: product.id),
                        detail: planDetail(for: product),
                        trial: store.trialDuration(for: product).map { "paywall.trial.free".localized($0) }
                    ) {
                        withAnimation(DS.Animation.micro) { selectedID = product.id }
                    }
                }
            }
        }
    }

    // MARK: - Purchase button

    private var purchaseButton: some View {
        Button {
            Task { await performPurchase() }
        } label: {
            Group {
                if isPurchasing {
                    ProgressView().tint(.white)
                } else {
                    Text(purchaseLabel).font(.headline)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
        }
        .buttonStyle(.glassProminent)
        .tint(.orange)
        .disabled(isPurchasing || store.products.isEmpty)
        .accessibilityIdentifier("paywall.purchase")
    }

    /// Prix après l'essai, toujours lisible à côté du bouton.
    @ViewBuilder
    private var trialTerms: some View {
        if let product = selectedProduct, let trial = store.trialDuration(for: product) {
            Text("paywall.trial.terms".localized(trial, product.displayPrice, periodLabel(for: product.id)))
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("paywall.trial.terms")
        }
    }

    private var selectedProduct: Product? {
        store.products.first { $0.id == selectedID }
    }

    private var redeemCodeButton: some View {
        Button {
            showOfferCodeRedemption = true
        } label: {
            HStack(spacing: DS.Spacing.md) {
                Image(systemName: "ticket.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                    .frame(width: 32, height: 32)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: DS.IconRadius.inline))

                VStack(alignment: .leading, spacing: 2) {
                    Text("paywall.redeemCode.title".localized)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                    Text("paywall.redeemCode.subtitle".localized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.tertiary)
            }
            .padding()
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: DS.Radius.card))
        }
        .buttonStyle(.pressable)
        .foregroundStyle(.primary)
        .disabled(isPurchasing)
    }

    private var purchaseLabel: String {
        guard let product = selectedProduct else {
            return "paywall.purchase.choosePlan".localized
        }
        if store.trialDuration(for: product) != nil {
            return "paywall.trial.button".localized
        }
        let format = product.id == StoreManager.lifetimeID
            ? "paywall.purchase.lifetime".localized
            : "paywall.purchase.subscribe".localized
        return String(format: format, product.displayPrice)
    }

    // MARK: - Footer

    private var restoreButton: some View {
        RestorePurchasesButton { dismiss() }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    private var legalLinks: some View {
        HStack(spacing: DS.Spacing.md) {
            Link("paywall.legal.privacy".localized,
                 destination: URL(string: "https://ouevazzy.github.io/MyTimePro-Support/privacy.html")!)
            Text("·").foregroundStyle(.tertiary)
            Link("paywall.legal.terms".localized,
                 destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var legalNote: some View {
        Text(selectedID == StoreManager.lifetimeID
             ? "paywall.legal.lifetime".localized
             : subscriptionLegal)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
    }

    private var subscriptionLegal: String {
        let legal = "paywall.legal.subscription".localized
        guard let product = selectedProduct, store.trialDuration(for: product) != nil else { return legal }
        return "paywall.trial.legal".localized + " " + legal
    }

    // MARK: - Helpers

    private func periodLabel(for id: String) -> String {
        id == StoreManager.monthlyID ? "paywall.plan.perMonth".localized : "paywall.plan.perYear".localized
    }

    private func planBadge(for id: String) -> String? {
        switch id {
        case StoreManager.annualID:   return "paywall.plan.popular".localized
        case StoreManager.lifetimeID: return "paywall.plan.bestDeal".localized
        default: return nil
        }
    }

    private func planDetail(for product: Product) -> String? {
        guard product.id == StoreManager.annualID else { return nil }
        let monthly = product.price / 12
        return String(format: "paywall.plan.monthlyEquiv".localized,
                      monthly.formatted(product.priceFormatStyle))
    }

    private func performPurchase() async {
        guard let product = store.products.first(where: { $0.id == selectedID }) else { return }
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            switch try await store.purchase(product) {
            case .success:
                if store.isPro {
                    showSuccess = true
                    try? await Task.sleep(for: .seconds(2))
                    dismiss()
                }
            case .pending:
                pendingMessage = "paywall.purchase.pending.message".localized
            case .cancelled:
                break
            case .verificationFailed:
                errorMessage = "paywall.error.verification".localized
            }
        } catch {
            errorMessage = "paywall.error.purchase".localized
        }
    }

    private func handleOfferCodeRedemption(_ result: Result<VerificationResult<StoreKit.Transaction>, Error>) {
        switch result {
        case .success(let verification):
            Task { @MainActor in
                guard await store.completeRedemption(verification) else {
                    errorMessage = "paywall.error.verification".localized
                    return
                }
                if store.isPro {
                    showSuccess = true
                    try? await Task.sleep(for: .seconds(2))
                    dismiss()
                }
            }
        case .failure(let error):
            AppLogger.error("StoreKit: rachat de code échoué", category: AppLogger.data, error: error)
            errorMessage = "paywall.error.redeemCode".localized
        }
    }
}

// MARK: - PlanCard

private struct PlanCard: View {
    let product: Product
    let isSelected: Bool
    let badge: String?
    let detail: String?
    let trial: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Spacing.md) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.orange : Color.secondary)
                    .animation(DS.Animation.micro, value: isSelected)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: DS.Spacing.sm) {
                        Text(planTitle)
                            .font(.subheadline).fontWeight(.semibold)
                        if let badge {
                            Text(badge)
                                .font(.caption2).fontWeight(.bold)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(.orange, in: Capsule())
                        }
                    }
                    if let detail {
                        Text(detail)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let trial {
                        Text(trial)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(product.displayPrice)
                        .font(.headline).fontWeight(.bold)
                    Text(periodLabel)
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding()
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.card)
                    .fill(Color(.secondarySystemGroupedBackground).opacity(isSelected ? 0.82 : 0.55))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.card)
                            .stroke(isSelected ? Color.orange : Color.clear, lineWidth: 2)
                    )
            )
            .dsContentSurface(cornerRadius: DS.Radius.card)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isSelected)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var planTitle: String {
        switch product.id {
        case StoreManager.monthlyID:  return "paywall.plan.monthly".localized
        case StoreManager.annualID:   return "paywall.plan.annual".localized
        case StoreManager.lifetimeID: return "paywall.plan.lifetime".localized
        default: return product.displayName
        }
    }

    private var periodLabel: String {
        switch product.id {
        case StoreManager.monthlyID:  return "paywall.plan.perMonth".localized
        case StoreManager.annualID:   return "paywall.plan.perYear".localized
        case StoreManager.lifetimeID: return "paywall.plan.oneTime".localized
        default: return ""
        }
    }
}

// MARK: - PaywallFeatureRow

struct PaywallFeatureRow: View {
    let icon: String
    let color: Color
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: DS.Spacing.md) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(color, in: RoundedRectangle(cornerRadius: DS.IconRadius.inline))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline).fontWeight(.medium)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }

            Spacer()

            Image(systemName: "checkmark")
                .font(.caption).fontWeight(.bold)
                .foregroundStyle(.green)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    PaywallView()
}

struct RestorePurchasesButton: View {
    var onSuccess: () -> Void = {}
    @State private var restoring = false
    @State private var message: String?

    var body: some View {
        Button {
            restoring = true
            Task {
                let result = await StoreManager.shared.restorePurchases()
                restoring = false
                switch result {
                case .restored: onSuccess()
                case .noPurchase: message = "paywall.restore.none".localized
                case .failed(let error): message = error
                }
            }
        } label: {
            if restoring { ProgressView() }
            else { Label("paywall.restore".localized, systemImage: "arrow.counterclockwise") }
        }
        .disabled(restoring)
        .alert("paywall.restore".localized, isPresented: Binding(
            get: { message != nil }, set: { if !$0 { message = nil } }
        )) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
    }
}
