import Foundation
import SwiftUI

/// Helper pour la localisation des strings
extension String {
    /// Localise une string avec des arguments optionnels
    func localized(_ arguments: CVarArg...) -> String {
        let format = NSLocalizedString(self, comment: "")
        // Locale courante : les « %.1f » des traductions s'écrivent « 5,5 » en français.
        return String(format: format, locale: .current, arguments: arguments)
    }
    
    /// Localise une string simple
    var localized: String {
        NSLocalizedString(self, comment: "")
    }
}

extension Double {
    /// Nombre décimal dans le format de la langue : « 5,5 » en français, « 5.5 » en anglais.
    /// Toujours `digits` chiffres après la virgule, comme l'ancien `String(format: "%.1f")`.
    func decimalText(_ digits: Int = 1, locale: Locale = .current) -> String {
        formatted(.number.precision(.fractionLength(digits)).grouping(.never).locale(locale))
    }
}
