import SwiftUI
import SwiftData
import StoreKit

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Bindable private var settings = UserSettings.shared

    // MARK: - State
    @State private var activeSection: SettingsSection? = nil
    @State private var showConfetti = false
    @State private var showPaywall = false
    @State private var showDiagnostics = false
    @State private var showOfferCodeRedemption = false
    @State private var subscriptionErrorMessage: String?
    @State private var showResetAlert = false
    @State private var resetBackupFile: ResetBackupFile?

    // Export
    @State private var exportType: ExportType?
    @State private var exportFormat: ExportFormat = .pdf
    @State private var exportYear = Calendar.current.component(.year, from: Date())
    @State private var exportMonth = Calendar.current.component(.month, from: Date())
    @AppStorage("userProfile.name") private var userName = ""
    @AppStorage("userProfile.company") private var userCompany = ""

    // MARK: - Body
    var body: some View {
        ZStack {
            if showConfetti {
                ConfettiView()
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .zIndex(999)
            }
            ScrollView {
                VStack(spacing: DS.Spacing.lg) {
                    profileHeader
                    SettingsGroup {
                        subscriptionCard
                        settingsDivider
                        WorkTimeSettingsSection(
                            settings: settings,
                            activeSection: $activeSection,
                            showConfetti: $showConfetti
                        )
                        settingsDivider
                        DisplaySettingsSection(
                            settings: settings,
                            activeSection: $activeSection
                        )
                    }
                    SettingsGroup {
                        FeaturesSettingsSection(activeSection: $activeSection)
                        settingsDivider
                        PrivacySettingsSection(activeSection: $activeSection)
                        settingsDivider
                        ExportSettingsSection(
                            activeSection: $activeSection,
                            exportType: $exportType,
                            exportFormat: $exportFormat,
                            userCompany: $userCompany
                        )
                    }
                    SettingsGroup {
                        aboutCard
                        settingsDivider
                        resetCard
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 30)
                // iPad : colonne de lecture centrée, la zone de défilement reste pleine largeur.
                .dsReadableWidth()
            }
            .scrollIndicators(.hidden)
            .dsScreenBackground(.gray)
        }
        .navigationTitle("navigation.settings".localized)
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: $showDiagnostics) { DiagnosticsView() }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .offerCodeRedemption(options: [], isPresented: $showOfferCodeRedemption) { result in
            handleOfferCodeRedemption(result)
        }
        .sheet(item: $exportType) { type in
            PDFExportView(
                type: type,
                format: $exportFormat,
                selectedYear: $exportYear,
                selectedMonth: $exportMonth,
                userCompany: $userCompany
            )
        }
        .alert("settings.reset.confirm.title".localized, isPresented: $showResetAlert) {
            // Sauvegarde CSV proposée même sans Pro avant d'effacer (seule exception au Pro)
            Button("settings.reset.exportFirst".localized) { exportBackupBeforeReset() }
            Button("action.cancel".localized, role: .cancel) { }
            Button("settings.reset.allData.button".localized, role: .destructive) { resetAllData() }
        } message: {
            Text("settings.reset.confirm.icloud.message".localized)
        }
        .sheet(item: $resetBackupFile) { file in
            ShareSheet(items: [file.url])
        }
        .alert("paywall.error.title".localized, isPresented: Binding(
            get: { subscriptionErrorMessage != nil },
            set: { if !$0 { subscriptionErrorMessage = nil } }
        )) {
            Button("OK") { subscriptionErrorMessage = nil }
        } message: {
            Text(subscriptionErrorMessage ?? "")
        }
    }

    // MARK: - Profile Header

    private var settingsDivider: some View {
        Divider()
            .padding(.leading, DS.Spacing.lg + DS.IconSize.sectionHeader + DS.Spacing.md)
    }

    private var profileHeader: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: DS.Spacing.md))
            : AnyLayout(HStackLayout(spacing: DS.Spacing.md))

        return VStack(spacing: DS.Spacing.md) {
            HStack(spacing: DS.Spacing.md) {
                RoundedRectangle(cornerRadius: DS.Radius.medium)
                    .fill(LinearGradient(
                        colors: [.blue, .purple],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .frame(width: 50, height: 50)
                    .overlay {
                        Text(userName.isEmpty ? "?" : String(userName.prefix(1)).uppercased())
                            .font(.system(.title2, design: .rounded))
                            .fontWeight(.bold)
                            .foregroundStyle(.white)
                    }

                VStack(alignment: .leading, spacing: 3) {
                    TextField("settings.profile.name".localized, text: $userName)
                        .font(.system(.body, design: .rounded))
                        .fontWeight(.semibold)
                    TextField("settings.profile.company".localized, text: $userCompany)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: DS.Radius.card))

            layout {
                StatisticCard(
                    title: "settings.weeklyHours".localized,
                    value: HoursFormatter.decimalText(hours: settings.weeklyHours, fractionLength: 0...1),
                    icon: "clock.fill", color: .blue
                )
                StatisticCard(
                    title: "settings.annualVacationDays".localized,
                    value: "\(settings.annualVacationDays) \("time.days".localized)",
                    icon: "sun.max.fill", color: .orange
                )
            }
        }
        .padding(.vertical, DS.Spacing.sm)
    }

    // MARK: - Subscription Card

    private var subscriptionCard: some View {
        SettingsCard(
            title: "settings.subscription.title".localized,
            icon: "star.fill",
            color: .orange,
            isExpanded: activeSection == .subscription,
            onToggle: {
                withAnimation(DS.Animation.cardToggle) {
                    activeSection = activeSection == .subscription ? nil : .subscription
                }
            }
        ) {
            VStack(spacing: DS.Spacing.sm) {
                // Status banner
                HStack(spacing: DS.Spacing.md) {
                    Image(systemName: StoreManager.shared.isPro ? "checkmark.seal.fill" : "lock.fill")
                        .font(.title2)
                        .foregroundStyle(StoreManager.shared.isPro ? .orange : .secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(StoreManager.shared.isPro
                             ? "WorkTimer Pro"
                             : "settings.subscription.free".localized)
                            .font(.headline)
                        Text(subscriptionPlanName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if StoreManager.shared.isPro {
                        Text("PRO")
                            .font(.caption2).fontWeight(.bold)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.orange, in: Capsule())
                    }
                }
                .padding(DS.Spacing.md)
                .background(
                    StoreManager.shared.isPro
                        ? Color.orange.opacity(0.1)
                        : Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: DS.Radius.medium)
                )

                if StoreManager.shared.isPro {
                    if StoreManager.shared.activeProductID == StoreManager.lifetimeID {
                        HStack(spacing: DS.Spacing.sm) {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(.orange)
                            Text("settings.subscription.lifetimeActive".localized)
                                .font(.subheadline)
                            Spacer()
                        }
                        .padding(DS.Spacing.md)
                        .background(Color(.tertiarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: DS.Radius.medium))
                    } else {
                        // Manage subscription
                        Button(action: openSubscriptionManagement) {
                            HStack(spacing: DS.Spacing.sm) {
                                Image(systemName: "creditcard.fill")
                                    .foregroundStyle(.orange)
                                Text("settings.subscription.manage".localized)
                                    .font(.subheadline)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(DS.Spacing.md)
                            .background(Color(.tertiarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: DS.Radius.medium))
                        }
                        .foregroundStyle(.primary)
                        .buttonStyle(.pressable)

                        redeemCodeButton
                    }
                } else {
                    // Upgrade button
                    Button(action: { showPaywall = true }) {
                        HStack {
                            Spacer()
                            Image(systemName: "star.fill")
                            Text("settings.subscription.upgrade".localized)
                                .fontWeight(.semibold)
                            Spacer()
                        }
                        .padding()
                        .background(
                            LinearGradient(colors: [.orange, .yellow],
                                           startPoint: .leading, endPoint: .trailing),
                            in: RoundedRectangle(cornerRadius: DS.Radius.medium)
                        )
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.pressable)

                    redeemCodeButton

                    RestorePurchasesButton()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(DS.Spacing.md)
                    .buttonStyle(.pressable)
                }

                // Legal links — always visible (Apple requirement)
                HStack(spacing: DS.Spacing.sm) {
                    Link(destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!) {
                        HStack(spacing: DS.Spacing.xs) {
                            Image(systemName: "doc.text.fill")
                                .foregroundStyle(.blue)
                            Text("settings.subscription.terms".localized)
                                .font(.subheadline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(DS.Spacing.md)
                        .background(Color(.tertiarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: DS.Radius.medium))
                    }
                    .foregroundStyle(.primary)

                    Link(destination: URL(string: "https://ouevazzy.github.io/MyTimePro-Support/privacy.html")!) {
                        HStack(spacing: DS.Spacing.xs) {
                            Image(systemName: "hand.raised.fill")
                                .foregroundStyle(.green)
                            Text("settings.subscription.privacy".localized)
                                .font(.subheadline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(DS.Spacing.md)
                        .background(Color(.tertiarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: DS.Radius.medium))
                    }
                    .foregroundStyle(.primary)
                }
            }
            .padding()
        }
    }

    private var redeemCodeButton: some View {
        Button {
            showOfferCodeRedemption = true
        } label: {
            HStack(spacing: DS.Spacing.sm) {
                Image(systemName: "ticket.fill")
                    .foregroundStyle(.orange)
                Text("paywall.redeemCode.title".localized)
                    .font(.subheadline)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(DS.Spacing.md)
            .background(Color(.tertiarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: DS.Radius.medium))
        }
        .foregroundStyle(.primary)
        .buttonStyle(.pressable)
    }

    private var subscriptionPlanName: String {
        guard StoreManager.shared.isPro, let id = StoreManager.shared.activeProductID else {
            return "settings.subscription.free".localized
        }
        switch id {
        case StoreManager.monthlyID:  return "paywall.plan.monthly".localized
        case StoreManager.annualID:   return "paywall.plan.annual".localized
        case StoreManager.lifetimeID: return "paywall.plan.lifetime".localized
        default: return "Pro"
        }
    }

    private func openSubscriptionManagement() {
        guard let url = URL(string: "itms-apps://apps.apple.com/account/subscriptions") else { return }
        openURL(url)
    }

    private func handleOfferCodeRedemption(_ result: Result<VerificationResult<StoreKit.Transaction>, Error>) {
        switch result {
        case .success(let verification):
            Task { @MainActor in
                guard await StoreManager.shared.completeRedemption(verification) else {
                    subscriptionErrorMessage = "paywall.error.verification".localized
                    return
                }
                guard StoreManager.shared.isPro else { return }

                withAnimation(DS.Animation.appear) {
                    showConfetti = true
                }
                try? await Task.sleep(for: .seconds(2))
                withAnimation(DS.Animation.appear) {
                    showConfetti = false
                }
            }
        case .failure(let error):
            AppLogger.error("StoreKit: rachat de code échoué", category: AppLogger.data, error: error)
            subscriptionErrorMessage = "paywall.error.redeemCode".localized
        }
    }

    // MARK: - About Card

    private var aboutCard: some View {
        SettingsCard(
            title: "settings.about.title".localized, icon: "info.circle.fill", color: .blue,
            isExpanded: activeSection == .about,
            onToggle: {
                withAnimation(DS.Animation.cardToggle) {
                    activeSection = activeSection == .about ? nil : .about
                }
            }
        ) {
            VStack(spacing: DS.Spacing.sm) {
                HStack {
                    Text("settings.version.label".localized)
                        .font(.subheadline)
                    Spacer()
                    Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(DS.Spacing.md)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: DS.Radius.medium))

                Button(action: sendSupportEmail) {
                    HStack(spacing: DS.Spacing.sm) {
                        Image(systemName: "envelope.fill")
                            .foregroundStyle(.blue)
                        Text("settings.support".localized)
                            .font(.subheadline)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(DS.Spacing.md)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: DS.Radius.medium))
                }
                .foregroundStyle(.primary)
                .buttonStyle(.pressable)

                Button(action: openPrivacyPolicy) {
                    HStack(spacing: DS.Spacing.sm) {
                        Image(systemName: "hand.raised.fill")
                            .foregroundStyle(.green)
                        Text("settings.privacyPolicy".localized)
                            .font(.subheadline)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(DS.Spacing.md)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: DS.Radius.medium))
                }
                .foregroundStyle(.primary)
                .buttonStyle(.pressable)

                Button { showDiagnostics = true } label: {
                    HStack(spacing: DS.Spacing.sm) {
                        Image(systemName: "stethoscope")
                            .foregroundStyle(.purple)
                        Text("settings.diagnostics".localized)
                            .font(.subheadline)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(DS.Spacing.md)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: DS.Radius.medium))
                }
                .foregroundStyle(.primary)
                .buttonStyle(.pressable)
            }
            .padding()
        }
    }

    // MARK: - Reset Card

    private var resetCard: some View {
        SettingsCard(
            title: "settings.reset".localized, icon: "arrow.counterclockwise", color: .red,
            isExpanded: activeSection == .reset,
            onToggle: {
                withAnimation(DS.Animation.cardToggle) {
                    activeSection = activeSection == .reset ? nil : .reset
                }
            }
        ) {
            VStack(spacing: DS.Spacing.lg) {
                HStack(spacing: DS.Spacing.lg) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle).foregroundStyle(.yellow)
                    VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                        Text("settings.reset.warning".localized).font(.headline).foregroundStyle(.orange)
                        Text("settings.reset.warning.icloud.message".localized).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding()
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: DS.Radius.medium))

                Button(role: .destructive) { showResetAlert = true } label: {
                    HStack {
                        Spacer()
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text("settings.reset.allData.button".localized).fontWeight(.semibold)
                        Spacer()
                    }
                    .padding()
                    .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: DS.Radius.medium))
                    .foregroundStyle(.red)
                }
            }
            .padding()
        }
    }

    // MARK: - Actions

    private func resetAllData() {
        do {
            try Self.eraseAllData(in: modelContext, settings: settings)
        } catch {
            modelContext.rollback()
            ErrorManager.shared.handleDataError("error.deletion".localized(error.localizedDescription))
        }
    }

    /// « Tout effacer » sans l'interface : journées, réglages, chrono en cours et
    /// commandes Siri en attente. Si la suppression échoue, rien d'autre n'est touché.
    static func eraseAllData(
        in modelContext: ModelContext,
        settings: UserSettings,
        timer: TimerManager = .shared,
        pendingSiriActions defaults: UserDefaults = .standard
    ) throws {
        // ✅ Suppression en lot : pas de chargement de toute la base en mémoire
        try modelContext.delete(model: WorkDay.self)
        try modelContext.save()
        settings.resetToDefaults()
        // ✅ Une session en cours recréerait une journée au départ : le chrono repart de
        // zéro, et widget Chrono, Centre de contrôle, montre et rappel de chrono oublié suivent.
        timer.reset()
        // Une commande Siri déposée avant l'effacement ne doit pas s'appliquer après.
        for action in PendingSiriAction.allCases {
            _ = action.consume(in: defaults)
        }
        // ✅ Les stats en cache ne survivent pas au reset ; widget, montre et écrans suivent
        WorkDayRepository(modelContext: modelContext).publishChanges()
    }

    /// Exporte toutes les journées en CSV puis ouvre la feuille de partage.
    /// Disponible même sans Pro : la réinitialisation efface les données sur
    /// tous les appareils du compte iCloud, il faut pouvoir en garder une copie.
    private func exportBackupBeforeReset() {
        let exporter = ExportDataActor(modelContainer: modelContext.container)
        let decimalHours = settings.useDecimalHours

        Task {
            guard let data = await exporter.generateCSVExport(
                start: .distantPast,
                end: .distantFuture,
                useDecimalHours: decimalHours
            ) else {
                ErrorManager.shared.handleExportError("export.error.csv".localized)
                return
            }

            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            let fileName = "WorkTimer-\(formatter.string(from: Date())).csv"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
            do {
                try data.write(to: url, options: .atomic)
                resetBackupFile = ResetBackupFile(url: url)
            } catch {
                AppLogger.error("Failed to write reset backup CSV", category: AppLogger.general, error: error)
                ErrorManager.shared.handleExportError(error.localizedDescription)
            }
        }
    }

    private func openPrivacyPolicy() {
        guard let url = URL(string: "https://ouevazzy.github.io/MyTimePro-Support/privacy.html") else { return }
        openURL(url)
    }

    private func sendSupportEmail() {
        let version = Bundle.main.appVersionString
        let subject = "settings.support.mail.subject".localized
        let body = "settings.support.mail.body".localized(version)
        let enc = CharacterSet.urlQueryAllowed
        guard let url = URL(string: "mailto:timeflowpro@gmail.com?subject=\(subject.addingPercentEncoding(withAllowedCharacters: enc) ?? "")&body=\(body.addingPercentEncoding(withAllowedCharacters: enc) ?? "")") else { return }
        openURL(url)
    }
}

// MARK: - Sauvegarde avant réinitialisation

/// Fichier CSV à partager avant la réinitialisation
private struct ResetBackupFile: Identifiable {
    let url: URL
    var id: URL { url }
}

// MARK: - Preview

#Preview {
    NavigationStack {
        SettingsView().modelContainer(for: WorkDay.self, inMemory: true)
    }
}
