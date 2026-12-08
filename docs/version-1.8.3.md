# WorkTimer 1.8.3 (build 67)

Corrections issues de la revue du 8 décembre 2026, après la 1.8.2 (branche `feature/corrections-1-8-3`).

À publier avant le 1er janvier 2027 : la première correction empêche le solde de congés de repartir de zéro au Nouvel An.

## Corrections

- **Date d'engagement** : jamais réglée, elle suivait l'année civile, et le solde de congés repartait du solde initial chaque 1er janvier. Elle est maintenant déduite une fois des journées saisies : l'année de la dernière journée d'avant l'année en cours, au moins 2026. Elle est enregistrée à midi, sous une clé iCloud à part (`vacationStartDate.seed`). Une date choisie par l'utilisateur l'emporte toujours. Rien n'est déduit tant que la base est vide.
- **Premier réglage de l'horaire** : sans journée saisie avant la date d'effet, il vaut aussi pour les jours passés, au lieu de laisser 41 h. Une date d'effet future garde toujours l'horaire actuel jusque-là.
- **Accueil** : il suit toujours le jour au retour au premier plan et à minuit. Les cartes de la semaine et du mois s'arrêtent à aujourd'hui, comme le solde de l'année.
- **Statistiques** : pour l'année en cours, les heures, le solde et les gains s'arrêtent à aujourd'hui, comme sur l'accueil. Les vacances, la maladie et les primes prévues restent comptées. Les années futures montrent leurs entrées prévues.
- **Rappels** : l'app réveillée en arrière-plan (notification, montre) attend de connaître le statut Pro avant de planifier les rappels. Plus de rappel un jour férié pour un client Pro.
- **Réglage changé sur un autre appareil** : rappels, widget, Siri et montre sont mis à jour.
- **Tout effacer** : arrête aussi le chrono en cours.
- **Montre** : « Cette semaine » repart à zéro le lundi (date du calcul envoyée par l'iPhone). Siri, le widget et la montre arrêtent la semaine à aujourd'hui.
- **Journée de nuit à la main** : une fin avant le début tombe le lendemain (22 h – 6 h), sans interrupteur. Une fin égale au début reste invalide.
- **Textes** : phrase Siri du solde (« Vous avez 2 h 30 d'avance »), exemples du format des heures tirés de l'export réel, pluriels du recalcul et espaces avant les deux-points.

## Notes de version

### Français
- Le solde de congés ne repart plus de zéro au 1er janvier
- Journée de nuit saisie à la main (ex. 22 h – 6 h)
- Accueil et statistiques à jour au retour dans l'app
- Corrections des rappels, de la montre et des textes

### Deutsch
- Der Urlaubssaldo beginnt am 1. Januar nicht mehr bei null
- Nachtschicht von Hand erfassen (z. B. 22–6 Uhr)
- Startseite und Statistiken beim Zurückkehren in die App aktuell
- Korrekturen bei Erinnerungen, Uhr und Texten

### English
- Your vacation balance no longer restarts from zero on January 1
- Enter a night shift by hand (e.g. 10 pm – 6 am)
- Home and statistics stay up to date when you return to the app
- Fixes for reminders, the watch and texts

## Vérifications faites

- Revue du code de la 1.8.2 : 13 points confirmés par vérification contradictoire, 12 corrigés (le 13e, solde de congés jamais négatif, est une règle voulue laissée en l'état).
- Corrections faites en 6 lots parallèles, chacun relu ; deux tours de relecture, puis une relecture finale de tout le diff (3 angles, constats vérifiés).
- 538 tests unitaires réussis. Tests d'interface : 38 réussis sur 40 (2 mesures de performance ignorées par défaut).
- Limites connues, non corrigées :
  - « Tout effacer » n'arrête pas un chrono qui tourne sur un autre appareil ;
  - le solde de congés de la montre peut rester celui de l'année passée jusqu'au premier envoi de l'iPhone en janvier ;
  - un nouvel appareil sans journée encore arrivée d'iCloud garde la date d'engagement en mémoire jusqu'à un prochain lancement.
- Non couvert par les tests : synchronisation iCloud réelle entre deux appareils, montre et widget sur appareil.
