//
//  WorkWeek.swift
//  WorkTimer + WorkTimerWidget
//
//  Calendrier de semaine unique de l'app et du widget : semaine ISO 8601,
//  du lundi au dimanche, la semaine 1 étant celle qui contient le premier
//  jeudi de l'année (règle suisse et européenne). L'accueil, la liste, le
//  calendrier, la feuille d'heures, Siri et le widget comptent ainsi les mêmes
//  semaines, quelle que soit la région du téléphone (dimanche aux États-Unis).
//  Ce fichier est compilé dans les deux cibles.
//

import Foundation

extension Calendar {
    /// Calendrier grégorien avec la semaine ISO 8601 ; langue et fuseau suivent le téléphone.
    static var workWeek: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .autoupdatingCurrent
        calendar.timeZone = .autoupdatingCurrent
        return calendar.withWorkWeekRules()
    }

    /// Même calendrier (fuseau et langue conservés) avec les règles de semaine ISO 8601 :
    /// lundi en premier, au moins quatre jours dans la semaine 1.
    func withWorkWeekRules() -> Calendar {
        var calendar = self
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    /// Vrai si les deux dates tombent dans la même semaine de travail, même quand
    /// elle chevauche deux années (lundi 28 décembre – dimanche 3 janvier).
    func isDate(_ date: Date, inSameWorkWeekAs other: Date) -> Bool {
        let rules = withWorkWeekRules()
        guard let first = rules.dateInterval(of: .weekOfYear, for: date),
              let second = rules.dateInterval(of: .weekOfYear, for: other) else { return false }
        return first.start == second.start
    }
}
