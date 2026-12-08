# WorkTimer 1.8.1 (build 65)

Corrections de l'audit du 6 décembre 2026 (PR #4, #5 et #6), plus des retouches d'affichage.

Le build 64 a été retiré de la vérification le 8 décembre et remplacé par le build 65. Celui-ci ajoute :
- les boutons ‹ › ronds de 44 pt ;
- les jours des rappels lisibles sans autorisation ;
- aux grandes tailles de texte, les totaux de Journées en colonne et les jours des rappels en 4 + 3 ;
- des tests d'interface plus rapides.

Notes App Store inchangées : la ligne « Corrections des calculs et de l'affichage » couvre ces retouches.

## Notes de version

### Français
- Solde d'heures supplémentaires de départ, daté : il n'est plus remis à zéro au 1er janvier
- Chrono : objectif du jour et correction de l'heure d'arrivée
- Calendrier : passez d'un jour à l'autre d'un glissement, menu rapide sur chaque jour
- Congés sur plusieurs jours en une seule saisie
- Recherche dans tout l'historique
- Siri ne remplace plus une journée déjà saisie
- Le bouton + des journées propose aujourd'hui
- Sauvegarde proposée avant de tout effacer
- Synchronisation iCloud et montre plus fiables
- Corrections des calculs et de l'affichage

### Deutsch
- Anfangssaldo der Überstunden mit Datum: Er wird am 1. Januar nicht mehr auf null gesetzt
- Stoppuhr: Tagesziel und Korrektur der Ankunftszeit
- Kalender: mit einem Wisch von Tag zu Tag, Schnellmenü auf jedem Tag
- Mehrtägiger Urlaub in einem Eintrag
- Suche im gesamten Verlauf
- Siri ersetzt keinen bereits erfassten Tag mehr
- Die Taste + der Arbeitstage schlägt heute vor
- Sicherung vor dem Löschen aller Daten
- Zuverlässigere Synchronisierung mit iCloud und der Uhr
- Korrekturen bei Berechnungen und Anzeige

### English
- Dated starting overtime balance: it is no longer reset on January 1
- Timer: daily goal and arrival time correction
- Calendar: swipe from day to day, quick menu on each day
- Multi-day time off in a single entry
- Search across your whole history
- Siri no longer replaces a day you already entered
- The + button in Work Days suggests today
- Backup offered before erasing everything
- More reliable iCloud and Apple Watch sync
- Calculation and display fixes

La 1.8.0 était déjà publiée : notes propres à la 1.8.1, saisies telles quelles dans App Store Connect.

## Vérifications faites

- Build 64 : 3570 tests unitaires réussis, 39/39 tests d'interface (contenu identique à `feature/audit-lot3`).
- Build 65 : tous les tests unitaires réussis (462 selon le décompte de `scripts/tests.sh`) et 37/39 tests d'interface (2 mesures de performance ignorées par défaut).
- Affichage vérifié sur iPhone 18 Pro aux tailles de texte normale, xLarge, AX1, AX2, AX3 et AX5. Les écrans de 390 à 393 pt et de 375 pt n'ont pas été vus sur simulateur : la disposition y est vérifiée par `ReminderDaysLayoutTests`.
- Non couvert par les tests : synchronisation iCloud réelle (CloudKit coupé en Debug), montre et widget
  sur appareil, commandes Siri à la voix.
