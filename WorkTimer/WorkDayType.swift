import Foundation
import SwiftUI

enum WorkDayType: String, Codable, CaseIterable {
    case work = "workDayType.work"
    case vacation = "workDayType.vacation"
    case halfDayVacation = "workDayType.halfDayVacation"
    case sickLeave = "workDayType.sickLeave"
    case compensatory = "workDayType.compensatory"
    case training = "workDayType.training"
    case holiday = "workDayType.holiday"
    
    /// Localized display name
    var localizedName: String {
        return rawValue.localized
    }
    
    var isWorkDay: Bool { self == .work }
    /// Règle unique « compte comme temps travaillé » : le travail et l'ancienne formation
    /// (gardée pour les données existantes, son `totalHours` vaut l'horaire du jour).
    /// Mêmes types que la feuille d'heures et le calcul du solde quotidien ; à utiliser
    /// partout où l'on additionne des heures travaillées (graphiques, PDF, diagnostic).
    var countsAsWorkedTime: Bool { self == .work || self == .training }
    
    var icon: String {
        switch self {
        case .work: return "briefcase.fill"
        case .vacation, .halfDayVacation: return "sun.max.fill"
        case .sickLeave: return "cross.case.fill"
        case .compensatory: return "arrow.2.squarepath"
        case .training: return "book.fill"
        case .holiday: return "star.fill"
        }
    }
    
    /// Couleur unique du type, partout dans l'app (liste, calendrier, graphiques).
    /// Source : DS.Colors. Le férié est violet : le jaune était illisible sur fond clair,
    /// et la récupération n'est plus verte pour ne pas se confondre avec un solde positif.
    var color: Color {
        switch self {
        case .work: return DS.Colors.work
        case .vacation: return DS.Colors.vacation
        case .halfDayVacation: return DS.Colors.halfDayVacation
        case .sickLeave: return DS.Colors.sickLeave
        case .compensatory: return DS.Colors.compensatory
        case .training: return DS.Colors.training
        case .holiday: return DS.Colors.holiday
        }
    }
} 