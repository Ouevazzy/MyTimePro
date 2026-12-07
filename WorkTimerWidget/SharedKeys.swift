//
//  SharedKeys.swift
//  WorkTimer + WorkTimerWidget
//
//  Contrat partagé entre l'app et le widget : identifiant de l'App Group et
//  clés de l'instantané des statistiques. Ce fichier est compilé dans les deux
//  cibles : une faute de frappe ou un renommage d'un seul côté ne compile plus.
//  Les valeurs ne doivent pas changer : elles désignent des données déjà écrites.
//

import Foundation

enum SharedKeys {
    /// App Group déclaré dans Signing & Capabilities de l'app et du widget.
    static let appGroupID = "group.jordan-payez.MyTimePro"

    /// Clés de l'instantané écrit par l'app (WidgetSnapshotService)
    /// et relu par le widget « Statistiques ».
    enum Snapshot {
        static let weeklyHours = "widget.weeklyHours"
        /// Solde cumulé d'heures sup (solde de départ + toutes les entrées jusqu'à
        /// aujourd'hui), et non plus le seul total de l'année : clé inchangée.
        static let overtimeSeconds = "widget.overtimeSeconds"
        static let vacationBalance = "widget.vacationBalance"
        static let updatedAt = "widget.updatedAt"
        /// Réglage « heures décimales », pour que le widget formate comme l'app.
        static let useDecimalHours = "widget.useDecimalHours"
    }
}
