import SwiftUI
import Testing
@testable import WorkTimer

/// Rend la rangée des jours de rappel à la largeur qu'elle reçoit dans la liste
/// des réglages, et compte ses lignes. Largeurs mesurées sur un iPhone de 402 pt
/// (marge de section 16 pt + marge de ligne 20 pt de chaque côté), reportées
/// sur les autres tailles d'écran.
@MainActor
@Suite("Disposition des jours de rappel")
struct ReminderDaysLayoutTests {
    private static let spacing: CGFloat = 8

    /// Largeur utile de la ligne pour chaque largeur d'écran.
    static let widths: [CGFloat] = [
        402 - 72, // iPhone 17 / 18 Pro
        393 - 72, // iPhone 15 / 16
        390 - 72, // iPhone 16e / 17e
        375 - 72  // iPhone SE / mini
    ]

    private func renderedHeight(width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        let view = ReminderDaysPicker(
            selection: .constant(Array(repeating: true, count: 7)),
            isEnabled: true
        )
        .frame(width: width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .dynamicTypeSize(size)

        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        return renderer.uiImage?.size.height ?? 0
    }

    /// Nombre de lignes : hauteur rendue rapportée à celle d'une seule ligne
    /// (même taille de texte, largeur illimitée).
    private func rows(width: CGFloat, size: DynamicTypeSize) -> Int {
        let oneRow = renderedHeight(width: 2000, size: size)
        let height = renderedHeight(width: width, size: size)
        guard oneRow > 0 else { return 0 }
        return Int(((height + Self.spacing) / (oneRow + Self.spacing)).rounded())
    }

    @Test("Taille de texte par défaut : les 7 jours sur une ligne, même sur un petit iPhone",
          arguments: widths)
    func defaultSizeKeepsOneRow(width: CGFloat) {
        #expect(rows(width: width, size: .large) == 1)
        #expect(rows(width: width, size: .xxxLarge) == 1)
    }

    @Test("Tailles d'accessibilité : 4 + 3, jamais un jour seul sur sa ligne",
          arguments: widths)
    func accessibilitySizesUseTwoRows(width: CGFloat) {
        // L'écran plafonne le texte de cette rangée à accessibility3.
        for size in [DynamicTypeSize.accessibility1, .accessibility2, .accessibility3] {
            #expect(rows(width: width, size: size) == 2, "\(size) à \(width) pt")
        }
    }
}
