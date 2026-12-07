import SwiftUI

struct SyncDetailsView: View {
    @Environment(ModernCloudService.self) private var cloudService

    private func friendlyErrorMessage(from error: Error) -> String {
        let description = error.localizedDescription.lowercased()

        if description.contains("network") || description.contains("connection") {
            return "sync.error.network".localized
        } else if description.contains("account") || description.contains("icloud") {
            return "sync.error.account".localized
        } else if description.contains("quota") || description.contains("space") {
            return "sync.error.quota".localized
        } else {
            return "sync.error.generic".localized
        }
    }

    var body: some View {
        List {
            Section {
                ModernCloudStatusView()
            }
            
            Section("sync.section.detailed".localized) {
                HStack {
                    Text("sync.lastSync.label".localized)
                    Spacer()
                    if let lastSync = cloudService.lastAccountCheckDate {
                        Text(lastSync.formatted(.relative(presentation: .named)))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("sync.lastSync.never".localized)
                            .foregroundStyle(.secondary)
                    }
                }
                
                if case .failed(let error) = cloudService.syncStatus {
                    HStack {
                        Text("sync.error.label".localized)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(friendlyErrorMessage(from: error))
                                .foregroundStyle(.red)
                                .font(.caption)
                            Text(error.localizedDescription)
                                .foregroundStyle(.secondary)
                                .font(.caption2)
                        }
                    }
                }
            }
            
            // Pas de bouton « Synchroniser » ni « Réinitialiser » : SwiftData synchronise
            // seul, et la vérification du compte se trouve dans la carte iCloud ci-dessus.

            Section {
                LabeledContent("sync.diagnostic.cloudkit".localized) {
                    Label(diagnosticTitle, systemImage: diagnosticIcon)
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(diagnosticColor)
                        .font(.callout)
                }

                LabeledContent("sync.diagnostic.environment".localized,
                               value: cloudService.cloudKitEnvironment)

                LabeledContent("sync.diagnostic.container".localized) {
                    Text(cloudService.cloudKitContainerID)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }
            } header: {
                Text("sync.diagnostic.section".localized)
            } footer: {
                Text("sync.diagnostic.note".localized)
            }

            Section("sync.section.about".localized) {
                Text("sync.about.description".localized)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("sync.title".localized)
    }

    // MARK: - Diagnostic CloudKit

    /// Trois cas : Debug (désactivé), repli local après un échec (indisponible), actif.
    private var diagnosticTitle: String {
        if cloudService.isUsingLocalFallback { return "cloud.status.unavailable".localized }
        return cloudService.isCloudKitActive
            ? "sync.diagnostic.enabled".localized
            : "sync.diagnostic.disabled".localized
    }

    private var diagnosticIcon: String {
        if cloudService.isUsingLocalFallback { return "xmark.circle.fill" }
        return cloudService.isCloudKitActive ? "checkmark.circle.fill" : "pause.circle.fill"
    }

    private var diagnosticColor: Color {
        if cloudService.isUsingLocalFallback { return .red }
        return cloudService.isCloudKitActive ? .green : .orange
    }
}

#Preview {
    NavigationStack {
        SyncDetailsView()
            .environment(ModernCloudService.shared)
    }
} 