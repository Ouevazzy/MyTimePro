//
//  WatchWeeklySummary.swift
//  WorkTimer + WorkTimerWidget + WorkTimerWatch
//
//  Heures « cette semaine » envoyées par l'iPhone à la montre, avec la date de
//  leur calcul. Ce fichier est compilé dans l'app, le widget et la montre :
//  l'iPhone et la montre lisent ainsi les mêmes clés, et la règle appliquée par
//  la montre se teste depuis les tests de l'app (la montre n'a pas de cible de tests).
//

import Foundation

struct WatchWeeklySummary: Equatable {
    /// Clés du contexte iPhone → montre propres au résumé de la semaine.
    enum Keys {
        static let weeklyHours = "weeklyHours"
        /// Moment du calcul du résumé : « cette semaine » ne vaut que pour sa semaine.
        static let summaryDate = "summaryDate"
        /// Moment de l'envoi du contexte (le rend unique à chaque envoi).
        static let sentAt = "sentAt"
    }

    let hours: Double
    /// Moment du calcul des heures sur l'iPhone, `nil` s'il est inconnu.
    let computedAt: Date?

    init(hours: Double, computedAt: Date?) {
        self.hours = hours
        self.computedAt = computedAt
    }

    /// Résumé de la semaine contenu dans un contexte reçu de l'iPhone.
    ///
    /// `nil` sans heures de la semaine : la montre garde alors ses heures et leur
    /// date, une date ne s'applique jamais seule. La date retenue est celle du
    /// calcul (le cache peut dater de la semaine passée quand l'iPhone est réveillé
    /// en arrière-plan le lundi) ; à défaut, celle de l'envoi (iPhone d'une version
    /// antérieure, ou cache écrit avant que la date du calcul y soit gardée).
    init?(context: [String: Any]) {
        guard let hours = context[Keys.weeklyHours] as? Double else { return nil }
        let interval = context[Keys.summaryDate] as? Double ?? context[Keys.sentAt] as? Double
        self.init(hours: hours, computedAt: interval.map(Date.init(timeIntervalSince1970:)))
    }
}
