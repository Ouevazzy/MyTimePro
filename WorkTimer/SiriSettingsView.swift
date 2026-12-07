//
//  SiriSettingsView.swift
//  WorkTimer
//
//  Écran des réglages Siri.
//

import SwiftUI
import AppIntents

// MARK: - Siri Settings View

struct SiriSettingsView: View {
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Label("settings.siri".localized, systemImage: "mic.fill")
                        .font(.headline)
                    
                    Text("siri.description".localized)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }
            
            Section("siri.section.timeTracking".localized) {
                shortcutRow(
                    phrase: "siri.phrase.arrival".localized,
                    description: "siri.description.arrival".localized,
                    icon: "clock.badge.checkmark",
                    color: .green
                )
                
                shortcutRow(
                    phrase: "siri.phrase.departure".localized,
                    description: "siri.description.departure".localized,
                    icon: "clock.badge.xmark",
                    color: .orange
                )
            }
            
            Section("siri.section.consult".localized) {
                shortcutRow(
                    phrase: "siri.phrase.overtime".localized,
                    description: "siri.description.overtime".localized,
                    icon: "clock.arrow.circlepath",
                    color: .blue
                )
                
                shortcutRow(
                    phrase: "siri.phrase.vacation".localized,
                    description: "siri.description.vacation".localized,
                    icon: "sun.max.fill",
                    color: .yellow
                )
            }

            Section("siri.section.add".localized) {
                shortcutRow(
                    phrase: "siri.phrase.quickAdd".localized,
                    description: "siri.description.quickAdd".localized,
                    icon: "calendar.badge.plus",
                    color: .purple
                )
            }

            Section("siri.section.navigate".localized) {
                shortcutRow(
                    phrase: "siri.phrase.openDestination".localized,
                    description: "siri.description.openDestination".localized,
                    icon: "arrow.forward.circle",
                    color: .indigo
                )

                shortcutRow(
                    phrase: "siri.phrase.openDate".localized,
                    description: "siri.description.openDate".localized,
                    icon: "calendar.badge.clock",
                    color: .blue
                )

                shortcutRow(
                    phrase: "siri.phrase.openPresetDate".localized,
                    description: "siri.description.openPresetDate".localized,
                    icon: "calendar.circle",
                    color: .teal
                )
            }
            
            Section {
                ShortcutsLink(action: {})
                    .shortcutsLinkStyle(.automatic)
                    .accessibilityLabel("siri.openShortcuts".localized)
            } footer: {
                Text("siri.automationHelp".localized)
            }
        }
        .navigationTitle("settings.siri".localized)
        .navigationBarTitleDisplayMode(.inline)
    }
    
    private func shortcutRow(phrase: String, description: String, icon: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 30)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(phrase)
                    .font(.subheadline)
                    .fontWeight(.medium)
                
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack {
        SiriSettingsView()
    }
}
