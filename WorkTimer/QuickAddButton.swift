//
//  QuickAddButton.swift
//  WorkTimer
//
//  Commande de saisie rapide dans la barre de navigation.
//

import SwiftUI

/// Bouton « + » d'ajout d'une journée, identique dans tous les onglets :
/// symbole seul dans la barre de navigation, à la place de l'action principale.
struct AddWorkDayButton: View {
    /// Identifiant propre à chaque onglet (tests d'interface).
    let accessibilityIdentifier: String
    let action: @MainActor () -> Void

    var body: some View {
        Button("calendar.day.add".localized, systemImage: "plus", action: action)
            .accessibilityIdentifier(accessibilityIdentifier)
    }
}

/// Saisie rapide de l'accueil : le bouton commun, avec sa feuille de saisie.
struct QuickAddButton: View {
    @State private var showAddSheet = false

    var body: some View {
        AddWorkDayButton(accessibilityIdentifier: "home.add") {
            Haptic.impact(.medium)
            showAddSheet = true
        }
        .sheet(isPresented: $showAddSheet) {
            NavigationStack {
                AddEditWorkDayView(workDay: WorkDay(
                    date: Calendar.current.startOfDay(for: Date()),
                    type: .work
                ))
            }
        }
    }
}

extension View {
    /// Une commande de navigation ne recouvre pas les données des cartes.
    func quickAddToolbar() -> some View {
        toolbar {
            ToolbarItem(placement: .primaryAction) {
                QuickAddButton()
            }
        }
    }
}

#Preview {
    NavigationStack {
        Color.clear
            .quickAddToolbar()
            .modelContainer(for: WorkDay.self, inMemory: true)
    }
}
