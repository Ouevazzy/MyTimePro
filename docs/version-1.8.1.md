# WorkTimer 1.8.1 (build 64)

Corrections de l'audit du 6 décembre 2026 (PR #4, #5 et #6).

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
- Mehrtägige Ferien in einem Eintrag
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
- Multi-day vacations in a single entry
- Search across your whole history
- Siri no longer replaces a day you already entered
- The + button in Work Days suggests today
- Backup offered before erasing everything
- More reliable iCloud and Apple Watch sync
- Calculation and display fixes

## Si la 1.8.0 n'est pas encore publiée

Ajouter en tête de chaque langue les lignes de `docs/version-1.8.0.md`, puisque les utilisateurs
découvriront les deux versions d'un coup.

## Vérifications faites

- 3570 tests unitaires réussis, 39/39 tests d'interface (contenu identique à `feature/audit-lot3`).
- Non couvert par les tests : synchronisation iCloud réelle (CloudKit coupé en Debug), montre et widget
  sur appareil, commandes Siri à la voix.
