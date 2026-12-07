//
//  PeriodNavigator.swift
//  WorkTimer
//
//  Sélecteur de période commun : précédent / titre / suivant, avec un bouton
//  « Aujourd'hui » facultatif. Utilisé par Journées, Statistiques, Graphiques
//  et la feuille d'heures pour une même apparence d'un écran à l'autre.
//

import SwiftUI

struct PeriodNavigator: View {
    let title: String
    let previousLabel: String
    let nextLabel: String
    var previousHint: String? = nil
    var nextHint: String? = nil
    /// Libellé VoiceOver du titre, s'il doit dire plus que le texte affiché.
    var titleAccessibilityLabel: String? = nil
    var canGoPrevious = true
    var canGoNext = true
    var previousIdentifier: String? = nil
    var nextIdentifier: String? = nil
    var titleIdentifier: String? = nil
    /// Retour à la période en cours : le bouton n'apparaît que si l'action est fournie.
    var onToday: (@MainActor () -> Void)? = nil
    let onPrevious: @MainActor () -> Void
    let onNext: @MainActor () -> Void

    var body: some View {
        HStack(spacing: DS.Spacing.sm) {
            stepButton(
                icon: "chevron.left",
                label: previousLabel,
                hint: previousHint,
                identifier: previousIdentifier,
                isEnabled: canGoPrevious,
                action: onPrevious
            )

            Spacer(minLength: 0)

            VStack(spacing: DS.Spacing.xs) {
                titleText

                if let onToday {
                    Button(action: onToday) {
                        Label("calendar.today".localized, systemImage: "calendar.badge.clock")
                            .font(.caption)
                            .foregroundStyle(.blue)
                            .padding(.horizontal, DS.Spacing.sm)
                            .padding(.vertical, DS.Spacing.xs)
                    }
                    .buttonStyle(.glass)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .animation(DS.Animation.navigation, value: onToday != nil)

            Spacer(minLength: 0)

            stepButton(
                icon: "chevron.right",
                label: nextLabel,
                hint: nextHint,
                identifier: nextIdentifier,
                isEnabled: canGoNext,
                action: onNext
            )
        }
    }

    @ViewBuilder
    private var titleText: some View {
        let text = Text(title)
            .font(.headline)
            .fontWeight(.semibold)
            .multilineTextAlignment(.center)
            .contentTransition(.numericText())
            .accessibilityIdentifier(titleIdentifier ?? "")
        if let titleAccessibilityLabel {
            text.accessibilityLabel(titleAccessibilityLabel)
        } else {
            text
        }
    }

    private func stepButton(
        icon: String,
        label: String,
        hint: String?,
        identifier: String?,
        isEnabled: Bool,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3)
                .fontWeight(.semibold)
                .frame(width: DS.Touch.minSize, height: DS.Touch.minSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.glass)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
        .accessibilityHint(hint ?? "")
        .accessibilityIdentifier(identifier ?? "")
    }
}

#Preview {
    PeriodNavigator(
        title: "décembre 2026",
        previousLabel: "accessibility.previousMonth".localized,
        nextLabel: "accessibility.nextMonth".localized,
        onToday: {},
        onPrevious: {},
        onNext: {}
    )
    .padding()
}
