# WorkTimer 1.8.2 (build 66)

Jours fériés suisses désactivables, un par un (branche `feature/feries-desactivables`).

Dans Réglages › Fonctionnalités › Jours fériés suisses, chaque jour férié du canton a son interrupteur. Un jour coupé redevient un jour de travail normal :
- le calendrier ne le marque plus comme férié ;
- les rappels d'arrivée et de départ sont envoyés ce jour-là ;
- le contrôle des saisies le signale s'il manque ;
- les absences sur plusieurs jours le comptent comme les autres ;
- « Ajouter les jours fériés » ne l'ajoute plus.

Le choix est gardé d'une année à l'autre et synchronisé par iCloud (clé `excludedHolidays`). Il reste valable si l'on change de canton. Une saisie « Férié » déjà enregistrée n'est pas supprimée.

## Notes de version

### Français
- Jours fériés suisses : désactivez un jour que votre employeur n'accorde pas, il redevient un jour de travail normal

### Deutsch
- Schweizer Feiertage: Schalten Sie einen Feiertag aus, den Ihr Arbeitgeber nicht gewährt – er wird wieder zu einem normalen Arbeitstag

### English
- Swiss holidays: turn off a holiday your employer doesn't give, and it becomes a normal working day again

## Vérifications faites

- 465 tests unitaires réussis, dont `SwissHolidaysTests` (jours exclus, Ascension le 1er mai à Neuchâtel en 2008, réglage synchronisé) et `EntryCheckTests` (8 décembre signalé en Valais une fois l'Immaculée Conception coupée).
- 38 tests d'interface réussis sur 40 (2 mesures de performance ignorées par défaut), dont `SwissHolidaysUITests.testExcludingHoliday` : coupe l'Ascension, relance l'app et vérifie que le choix est gardé.
- Capture vérifiée : l'Ascension est grisée, les autres jours restent actifs.
- Non couvert par les tests : synchronisation iCloud réelle entre deux appareils (CloudKit coupé en Debug).
