# Audit de WorkTimer : rapport final

## En bref

WorkTimer est une app solide. Les calculs principaux sont testés et les performances sont bonnes : aucun écran ne rame vraiment, les gains possibles sont petits. Trois problèmes touchent directement les heures de l'utilisateur et passent en premier.

1. Le bouton + de l'onglet Journées propose le 1er du mois au lieu d'aujourd'hui (F96).
2. L'ajout rapide et l'arrêt du chrono par Siri peuvent écraser une saisie du jour (F48).
3. Le solde d'heures sup repartira à zéro le 1er janvier 2027, dans moins d'un mois, et il n'existe aucun solde de départ (F98).

Ensuite, un défaut revient souvent : rien n'écoute les données reçues d'iCloud. Les écrans, le widget et la montre restent donc en retard, et le solde d'un jour peut même être compté deux fois (F06, F50, F68). Enfin, les couleurs, les formats d'heures et l'accessibilité VoiceOver manquent de cohérence d'un écran à l'autre.

## À corriger en priorité

| Id | Problème | Fichier:ligne | Sévérité | Effort |
|---|---|---|---|---|
| F96 | Le bouton + de Journées propose le 1er du mois au lieu d'aujourd'hui | [WorkDaysListView.swift:97](WorkTimer/WorkDaysListView.swift:97) | important | S |
| F48 | L'ajout rapide Siri et l'arrêt Siri sans chrono écrasent une entrée existante du jour | [SiriActionProcessor.swift:131](WorkTimer/SiriActionProcessor.swift:131) | important | S |
| F98 | Le solde d'heures sup repart à zéro chaque 1er janvier, sans solde de départ | [HomeTabView.swift:198](WorkTimer/HomeTabView.swift:198) | important | M |

---

## Performance

**F04 : Chaque lancement relit et regroupe toute la base sur le thread principal** · mineur · effort S
[WorkTimerapp.swift:164](WorkTimer/WorkTimerapp.swift:164)
- **Problème :** au démarrage, `reconcileAllDailyOvertime` charge toutes les journées et recalcule le solde de chaque date sur le thread principal. Cela prend quelques dizaines de ms à chaque lancement à froid.
- **Correction :** faire ce travail dans un `@ModelActor` en arrière-plan, en ne chargeant que les champs utiles. Un simple drapeau « déjà fait » ne suffit pas : on perdrait le filet pour les données qui arrivent d'anciens appareils.

**F07 : L'export PDF charge toute la base, même pour un seul mois** · mineur · effort S
[PDFExportView.swift:434](WorkTimer/PDFExportView.swift:434)
- **Problème :** l'export lit tout l'historique, puis filtre en mémoire. Le report de congés reparcourt toutes les entrées pour chaque année.
- **Correction :** faire deux lectures. L'une limitée à la période exportée, l'autre limitée aux congés avec `propertiesToFetch`, comme le fait déjà `SiriSummaryCacheService`.

**F08 : L'écran Diagnostic recalcule le report de congés à chaque rendu** · mineur · effort S
[DiagnosticsView.swift:343](WorkTimer/DiagnosticsView.swift:343)
- **Problème :** `carryoverHistory`, `yearStats` et `duplicateEntries` sont recalculés à chaque rendu, et le coût grandit avec le carré du nombre d'années.
- **Correction :** calculer une fois dans `.task(id: selectedYear)`, garder le résultat dans des `@State`, et cumuler le report en un seul passage.

**F09 : Les graphiques relisent tout l'historique pour lister les années** · mineur · effort S
[ChartsView.swift:172](WorkTimer/ChartsView.swift:172)
- **Problème :** `fetchAvailableYears()` lit toutes les journées à chaque changement d'année. Seules deux colonnes indexées sont chargées, donc le coût reste faible.
- **Correction :** faire deux requêtes avec `fetchLimit = 1` (la première et la dernière date), une seule fois par ouverture.

**F11 : La liste Journées est détruite puis recréée à chaque apparition ou fermeture de feuille** · moyen · effort S
[WorkDaysListView.swift:115](WorkTimer/WorkDaysListView.swift:115)
- **Problème :** `isFilteringData = true` remplace la liste par un indicateur de chargement. On perd la position de défilement et l'écran clignote, même après « Annuler ».
- **Correction :** garder la liste affichée pendant le rechargement (indicateur seulement au premier chargement). Ne recharger qu'après une vraie sauvegarde.

**F13 : Le glissement en vue Jour recalcule tout CalendarView à chaque image** · mineur · effort M
[CalendarView.swift:667](WorkTimer/CalendarView.swift:667)
- **Problème :** `dragOffset` est un `@State` de la vue racine, donc tout le calendrier est réévalué pendant le geste.
- **Correction :** passer à `@GestureState`, ou isoler le geste dans une petite sous-vue (`DayPagerView`).

## Graphique

**F12 : Le graphique mensuel empile le solde sur le total** · moyen · effort S
[ChartsSubviews.swift:130](WorkTimer/ChartsSubviews.swift:130)
- **Problème :** les deux `BarMark` partagent le même x et Swift Charts les empile. Un mois en retard affiche donc une barre plus haute, et l'axe Y devient faux.
- **Correction :** utiliser `stacking: .unstacked`, ou des barres côte à côte avec `.position(by:)`, ou un trait d'objectif par mois.

**F17 : Lignes de référence et ligne zéro dessinées une fois par barre ; hauteur fixe du graphique du solde** · mineur · effort S
[StatsOvertimeChart.swift:65](WorkTimer/StatsOvertimeChart.swift:65)
- **Problème :** la ligne zéro est répétée pour chaque mois, sans nom, et VoiceOver la lit. La hauteur de 160 pt ne suit pas la taille du texte.
- **Correction :** sortir la `RuleMark` de la boucle, ajouter `.accessibilityHidden(true)` et passer la hauteur en `@ScaledMetric`.

**F18 : La ligne rouge « maintenant » de la vue Jour ne bouge pas** · mineur · effort S
[CalendarDayViews.swift:439](WorkTimer/CalendarDayViews.swift:439)
- **Problème :** `Date()` n'est lu qu'au rendu. La ligne reste donc à l'heure d'ouverture de l'écran.
- **Correction :** envelopper seulement l'indicateur dans `TimelineView(.everyMinute)`.

**F22 : Trois palettes différentes pour les types de journée** · moyen · effort S
[WorkDayType.swift:34](WorkTimer/WorkDayType.swift:34)
- **Problème :** les vacances sont orange dans le calendrier et vertes dans les graphiques, la maladie passe du rouge à l'orange, et DS.Colors forme une 3e palette. Les icônes de StatsView diffèrent aussi.
- **Correction :** une seule source. `WorkDayType.color` lit DS.Colors et `ChartPalette` renvoie `type.color`. Utiliser `type.icon` partout.

**F23 : Deux verts et deux rouges pour le même solde** · moyen · effort S
[WorkDaysListView.swift:1002](WorkTimer/WorkDaysListView.swift:1002)
- **Problème :** la liste, les graphiques, le widget et la montre utilisent `Color.green/red`, alors que le reste de l'app utilise `DS.Colors.balance`. Sur l'accueil, deux verts différents se suivent.
- **Correction :** remplacer partout par `DS.Colors.balance/positive/negative` et ajouter les couleurs aux cibles widget et montre.

**F25 : Les couleurs des congés s'inversent selon l'écran** · mineur · effort S
[VacationsView.swift:260](WorkTimer/VacationsView.swift:260)
- **Problème :** « Pris » est orange sur l'accueil et vert dans le détail ; « Reste » est vert puis orange.
- **Correction :** une seule règle : pris = orange, reste = `DS.Colors.balance`, dans les trois écrans.

**F26 : Les encadrés gris des Réglages disparaissent en mode sombre** · mineur · effort M
[WorkTimeSettingsSection.swift:177](WorkTimer/WorkTimeSettingsSection.swift:177)
- **Problème :** `systemGray6` sur `secondarySystemGroupedBackground` donne la même couleur (#1C1C1E) en mode sombre.
- **Correction :** créer une surface `DS.Surface.nested` (`tertiarySystemGroupedBackground`) avec `DS.Radius.medium`.

**F27 : Les widgets ignorent les modes teinté et verrouillé** · mineur · effort M
[WorkTimerWidget.swift:105](WorkTimerWidget/WorkTimerWidget.swift:105)
- **Problème :** il n'y a ni `widgetAccentable` ni `AccessoryWidgetBackground`. Le rendu teinté est plat et le libellé « ouvrir l'app » est mal adapté au cercle.
- **Correction :** `.widgetAccentable()` sur le chiffre principal, `AccessoryWidgetBackground` dans le cercle, et une icône seule pour `needsRefresh`.

**F29 : Graphiques sans unité, sans légende complète et sans lecture de valeur** · mineur · effort M
[ChartsSubviews.swift:74](WorkTimer/ChartsSubviews.swift:74)
- **Problème :** la ligne orange pointillée n'est pas expliquée, les axes n'ont pas d'unité, et toucher une barre n'affiche rien.
- **Correction :** une légende « Horaire prévu », l'unité « h » sur les axes, et `chartXSelection` avec annotation.

**F30 : Trois boutons « + » et quatre sélecteurs de période différents** · mineur · effort M
[WorkDaysListView.swift:393](WorkTimer/WorkDaysListView.swift:393)
- **Problème :** chaque onglet a sa propre façon d'ajouter une journée et de changer de période. `plus.circle.fill` dessine un cercle dans une capsule Liquid Glass.
- **Correction :** un `Button("Ajouter", systemImage: "plus")` en `.primaryAction` partout, et un composant `PeriodNavigator`.

**F31 : Boutons en dégradé vert maison dans l'export** · mineur · effort S
[PDFExportView.swift:150](WorkTimer/PDFExportView.swift:150)
- **Problème :** les dégradés vert et mint avec texte blanc ne suivent pas le style système.
- **Correction :** `.buttonStyle(.glassProminent).controlSize(.large).tint(.green)`, sans dégradé ni ombre.

**F32 : Aucune mise en page pour l'iPad ou le paysage** · moyen · effort M
[HomeTabView.swift:49](WorkTimer/HomeTabView.swift:49)
- **Problème :** l'app est proposée sur iPad, mais ses cartes s'étirent sur plus de 1 000 points de large.
- **Correction :** limiter la largeur du contenu (`.frame(maxWidth: 700)`), et prévoir éventuellement une grille à deux colonnes en largeur régulière.

**F103 : Widget : le solde de l'année s'affiche sous « Cette semaine »** · mineur · effort S
[WorkTimerWidget.swift:156](WorkTimerWidget/WorkTimerWidget.swift:156)
- **Problème :** dans le petit widget et sur l'écran verrouillé, le solde annuel n'a aucun libellé, donc on le lit comme celui de la semaine.
- **Correction :** ajouter un libellé court (« Solde 2026 ») et respecter le réglage décimal (voir F28).

## Bugs

**F96 : Le bouton + de Journées propose le 1er du mois** · important · effort S
[WorkDaysListView.swift:97](WorkTimer/WorkDaysListView.swift:97)
- **Problème :** `defaultNewWorkDayDate` renvoie le premier jour du mois affiché. C'est une régression du commit 617b118, et une journée est vite enregistrée au mauvais jour.
- **Correction :** reprendre la règle du calendrier : aujourd'hui si le mois affiché est le mois en cours, sinon le 1er. Ajouter un test.

**F48 : L'ajout rapide et l'arrêt Siri écrasent une entrée du jour** · important · effort S
[SiriActionProcessor.swift:131](WorkTimer/SiriActionProcessor.swift:131)
- **Problème :** Siri reprend la dernière entrée modifiée du jour et change son type. Exemple : une demi-journée de vacances efface 4 h de travail.
- **Correction :** créer une nouvelle entrée, sauf s'il en existe déjà une du même type. Ne compléter qu'une entrée de travail encore ouverte. Ajouter un test avec deux entrées le même jour.

**F49 : Absence d'une journée entière plus travail le même jour : toute la cible est déduite** · moyen · effort S
[WorkTimeCalculations.swift:36](WorkTimer/WorkTimeCalculations.swift:36)
- **Problème :** seules les demi-journées réduisent la cible. Un férié avec 3 h de travail donne −5,2 h au lieu de +3 h.
- **Correction :** prévoir une règle par type d'absence (cible à 0 pour férié et vacances) et appliquer la moitié dans la branche compensation. Le cas « malade l'après-midi » demande un choix produit, par exemple un type demi-journée maladie.

**F51 : Le graphique mensuel oublie les jours de compensation dans les heures sup** · moyen · effort S
[ChartsDataService.swift:103](WorkTimer/ChartsDataService.swift:103)
- **Problème :** le graphique ne garde que le type `.work`. La barre affiche alors +2 h quand le résumé, sur le même écran, affiche −6,2 h.
- **Correction :** additionner `overtimeSeconds` de toutes les entrées, et garder le filtre `.work` seulement pour les heures travaillées.

**F90 : Les heures affichées perdent une minute (widget : 45 % des valeurs)** · moyen · effort S
[WorkTimerWidget.swift:62](WorkTimerWidget/WorkTimerWidget.swift:62)
- **Problème :** une troncature sans arrondi enlève une minute à des durées exactes (440 min s'affiche « 7h19 »). Le widget, la liste et le calendrier diffèrent alors de l'accueil et du PDF.
- **Correction :** `Int((hours * 60).rounded())`, une seule fonction partagée, et un test sur les valeurs de 0 à 3000 minutes.

**F59 : Le chrono et les saisies de la montre attendent que l'app iPhone soit ouverte** · moyen · effort M
[WorkTimerapp.swift:103](WorkTimer/WorkTimerapp.swift:103)
- **Problème :** WCSession n'est activée que dans la `.task` de la scène, et `transferUserInfo` ne réveille pas l'iPhone. Rien n'est perdu, mais tout est en retard.
- **Correction :** activer la session dans `didFinishLaunching` et utiliser `sendMessage` quand l'iPhone est joignable, en gardant `transferUserInfo` en secours.

**F60 : Le résumé de la montre n'est pas mis à jour après une saisie sur l'iPhone** · moyen · effort S
[SiriSummaryCacheService.swift:44](WorkTimer/SiriSummaryCacheService.swift:44)
- **Problème :** `refresh(using:)` met à jour Siri et le widget, mais pas la montre.
- **Correction :** appeler `PhoneWatchConnectivity.shared.pushSummary()` à la fin de `refresh`.

**F52 : Voyage dans un autre fuseau : les journées changent de date** · mineur · effort L
[TimerManager.swift:170](WorkTimer/TimerManager.swift:170)
- **Problème :** le jour est stocké comme le minuit local. Vers l'ouest, toutes les journées reculent d'un jour.
- **Correction :** une clé de jour stable (AAAAMMJJ), ou un calendrier à fuseau fixe partagé par tous les regroupements.

**F54 : Le sélecteur de pause enregistre une mauvaise durée les jours de changement d'heure** · mineur · effort S
[AddEditWorkDayView.swift:58](WorkTimer/AddEditWorkDayView.swift:58)
- **Problème :** la pause est stockée comme une heure du jour. Le 25.10, choisir « 03:00 » enregistre 4 h.
- **Correction :** deux roues heures/minutes, ou une ancre fixe en UTC.

**F55 : L'horaire quotidien arrondi à 2 décimales décale le solde et donne « -0h00 »** · mineur · effort S
[WorkTimeSettingsSection.swift:81](WorkTimer/WorkTimeSettingsSection.swift:81)
- **Problème :** la valeur arrondie écrase la valeur exacte (cas de 3, 4, 6 ou 7 jours travaillés), et le signe s'affiche même quand les minutes valent 0.
- **Correction :** supprimer les deux affectations `standardDailyHours = calculatedDailyHours`, et n'afficher le signe que si les minutes arrondies sont différentes de 0.

**F56 : Le sélecteur par jour change 8h12 en 8h15 même sans modification** · mineur · effort S
[WorkTimeSettingsSection.swift:563](WorkTimer/WorkTimeSettingsSection.swift:563)
- **Problème :** le sélecteur arrondit au quart d'heure dès l'ouverture, et « Enregistrer » crée un historique de contrat pour rien.
- **Correction :** minutes de 1 en 1, ou ne rien enregistrer si la valeur n'a pas changé.

**F57 : Numéros et limites de semaine différents selon l'écran** · mineur · effort S
[WorkDaysListView.swift:550](WorkTimer/WorkDaysListView.swift:550)
- **Problème :** le calendrier et la feuille d'heures utilisent la semaine ISO, alors que l'accueil, la liste, Siri et le widget suivent la région. Cela ne touche que des régions comme en_US.
- **Correction :** un seul calendrier de semaine pour tous les écrans.

**F101 : Appui long dans le calendrier : seule la première entrée du jour est accessible** · mineur · effort S
[CalendarSections.swift:206](WorkTimer/CalendarSections.swift:206)
- **Problème :** le menu agit sur `workDays.first` (la plage la plus tôt) et ne propose pas d'ajouter une plage. Toucher le jour reste possible.
- **Correction :** un sous-menu par entrée, plus « Ajouter une plage » proposé dans tous les cas.

## Données et synchro

**F01 : Le recalcul d'horaire marque toutes les journées comme modifiées** · moyen · effort S
[WorkDay.swift:102](WorkTimer/WorkDay.swift:102)
- **Problème :** `calculateHours()` appelle toujours `markModified()`. Changer le taux horaire salit donc tout l'historique, et la sauvegarde suivante renvoie tout vers iCloud.
- **Correction :** n'appeler `markModified()` que si une valeur change, faire `rollback()` quand rien n'a changé, et retirer `hourlyRate` de l'empreinte qui déclenche le recalcul.

**F06 : Les données reçues d'iCloud ne rafraîchissent ni les écrans, ni le widget, ni la montre** · moyen · effort M
[HomeTabView.swift:118](WorkTimer/HomeTabView.swift:118)
- **Problème :** aucun code n'observe `NSPersistentStoreRemoteChange`. Après une synchro, ou au lancement à froid, l'accueil et les statistiques restent anciens jusqu'à un changement d'onglet.
- **Correction :** un service unique qui écoute les imports (avec un délai d'environ 1 s pour les regrouper), vide `StatsCache` et rafraîchit Siri, le widget et la montre.

**F50 : Synchro entre deux appareils : la cible du jour peut être déduite deux fois** · moyen · effort M
[WorkTimerapp.swift:99](WorkTimer/WorkTimerapp.swift:99)
- **Problème :** si l'iPhone et l'iPad saisissent chacun une plage le même jour, le solde affiche −8 h au lieu de 0, car le rapprochement ne tourne qu'au lancement.
- **Correction :** rapprocher les dates touchées à chaque import CloudKit (lié à F06).

**F97 : Deuxième plage d'un même jour pré-remplie avec les mêmes heures, sans alerte de chevauchement** · moyen · effort M
[AddEditWorkDayView.swift:213](WorkTimer/AddEditWorkDayView.swift:213)
- **Problème :** la plage de l'après-midi s'ouvre avec les heures du matin. Si on oublie de changer le début, les heures sont comptées deux fois.
- **Correction :** si le jour a déjà des plages, faire commencer la nouvelle à la fin de la dernière, avertir en cas de recouvrement, et ajouter un type `overlap` dans EntryCheck.

**F61 : Si le conteneur CloudKit échoue, l'app repasse en local sans prévenir** · mineur · effort M
[WorkTimerapp.swift:62](WorkTimer/WorkTimerapp.swift:62)
- **Problème :** l'écran de diagnostic affiche « activé » alors que l'app tourne sur le conteneur de secours. Un échec de migration fait planter l'app à chaque lancement. Ce chemin reste rare.
- **Correction :** afficher « Synchronisation iCloud indisponible » avec un bouton « Réessayer », et prévoir un écran de secours plutôt que `fatalError`.

**F63 : Le solde est réécrit au lancement avec des réglages pas encore reçus d'iCloud** · mineur · effort M
[WorkTimerapp.swift:162](WorkTimer/WorkTimerapp.swift:162)
- **Problème :** si les journées arrivent avant les réglages, les soldes sont recalculés avec l'ancien horaire. Il faut un ordre de synchro précis, et tout se corrige au lancement suivant.
- **Correction :** lancer la réconciliation après le premier `didChangeExternallyNotification`, ou une seule fois par version.

**F65 : Le nettoyage des entrées fantômes peut supprimer une journée avec note** · mineur · effort S
[WorkDay.swift:269](WorkTimer/WorkDay.swift:269)
- **Problème :** la note n'est pas vérifiée et aucun test ne couvre ce nettoyage. Seules d'anciennes données sont concernées.
- **Correction :** ajouter « note vide » au filtre, et écrire des tests (journée conservée, absence conservée, entrée vide supprimée).

**F67 : Les heures totales ne sont pas calculées de la même façon selon l'écran** · mineur · effort M
[ChartsDataService.swift:183](WorkTimer/ChartsDataService.swift:183)
- **Problème :** une ancienne entrée « formation » compte dans les Statistiques et l'Accueil, mais pas dans les Graphiques, le PDF ni le Diagnostic.
- **Correction :** une seule règle (`countsAsWorkedTime`) et une seule fonction d'agrégation.

## Accessibilité

**F24 : Le jaune des jours fériés est presque illisible** · moyen · effort S
[WorkDayType.swift:41](WorkTimer/WorkDayType.swift:41)
- **Problème :** le texte jaune sur fond blanc ou jaune pâle a un contraste d'environ 1,5:1.
- **Correction :** férié en violet ou indigo (comme `DS.Colors.holiday`), et texte en `.primary` sur fond teinté.

**F36 : VoiceOver ne lit pas le solde des en-têtes de semaine** · moyen · effort S
[WorkDaysListView.swift:799](WorkTimer/WorkDaysListView.swift:799)
- **Problème :** `accessibilityLabel` remplace le chiffre. VoiceOver dit « Heures supp. » sans valeur ni signe.
- **Correction :** un libellé qui dépend du signe, avec `.accessibilityValue(balance)`. Supprimer `CustomSectionHeader`, qui est du code mort.

**F38 : Avec « Réduire la transparence », les pastilles du calendrier deviennent peu lisibles** · moyen · effort S
[CalendarDayViews.swift:40](WorkTimer/CalendarDayViews.swift:40)
- **Problème :** texte blanc sur fond opaque gris, orange ou jaune, avec perte du vert et du rouge du solde. Cela ne touche que les modes stack et détails.
- **Correction :** garder un fond opaque clair avec la couleur du texte, et vérifier un contraste d'au moins 4,5:1.

**F40 : Graphique mensuel : surplus et déficit cachés à VoiceOver et distingués par la seule couleur** · moyen · effort M
[ChartsSubviews.swift:129](WorkTimer/ChartsSubviews.swift:129)
- **Problème :** la barre du solde est `accessibilityHidden`, et le signe n'est montré que par le vert ou le rouge.
- **Correction :** ajouter le solde dans `accessibilityValue`, un signe ou un motif dans la légende, et un `AXChartDescriptorRepresentable`.

**F34 : Le chrono et les grands chiffres des réglages ne suivent pas Dynamic Type** · mineur · effort S
[LiveTimerCard.swift:135](WorkTimer/LiveTimerCard.swift:135)
- **Problème :** la taille est fixe à 40 pt, alors que le solde juste en dessous suit la taille du texte.
- **Correction :** `@ScaledMetric(relativeTo: .largeTitle)` pour les quatre textes concernés.

**F37 : Calendrier : le dépassement ou le manque n'est montré que par la couleur** · mineur · effort S
[CalendarDayViews.swift:79](WorkTimer/CalendarDayViews.swift:79)
- **Problème :** la pastille n'a ni signe ni flèche, et VoiceOver n'annonce pas le solde de la cellule. L'aperçu du jour compense en partie.
- **Correction :** ajouter le solde signé dans le libellé VoiceOver, et un petit +/− dans la pastille.

**F39 : Chrono : VoiceOver ne lit ni la pause ni l'alerte de plus de 24 h** · mineur · effort S
[LiveTimerCard.swift:159](WorkTimer/LiveTimerCard.swift:159)
- **Problème :** le libellé explicite remplace tout le contenu regroupé.
- **Correction :** mettre la pause et l'alerte dans `.accessibilityValue`.

**F41 : Apple Watch : boutons Pause et Départ en icône seule** · mineur · effort S
[WatchTimerView.swift:67](WorkTimerWatch/WatchTimerView.swift:67)
- **Problème :** aucun `accessibilityLabel`. VoiceOver lit « Arrêter » au lieu de « Départ ».
- **Correction :** ajouter des libellés, avec de nouvelles clés pour reprendre et pour le départ.

**F42 : Liste Journées : boutons Ajouter et Filtrer sans libellé, état du filtre non annoncé** · mineur · effort S
[WorkDaysListView.swift:393](WorkTimer/WorkDaysListView.swift:393)
- **Problème :** VoiceOver ne dit jamais qu'un filtre est actif.
- **Correction :** `.accessibilityValue` ou le trait `.isSelected` sur le filtre, et un libellé explicite sur Ajouter.

**F43 : Réglage des heures hebdomadaires : boutons +/− sans libellé précis, préréglages non annoncés** · mineur · effort S
[DisplaySettingsSection.swift:144](WorkTimer/DisplaySettingsSection.swift:144)
- **Problème :** la mention « 30 minutes » manque, le préréglage actif n'est pas annoncé, et l'animation ignore « Réduire les animations ».
- **Correction :** libellés explicites, `.isSelected` sur le préréglage actif, animation soumise à reduceMotion, et `@ScaledMetric` pour la taille 60.

**F44 : Liste Journées : colonne date de 40 pt fixe et détail coupé en grande taille de texte** · mineur · effort S
[WorkDaysListView.swift:918](WorkTimer/WorkDaysListView.swift:918)
- **Problème :** le numéro du jour est tronqué aux tailles d'accessibilité.
- **Correction :** `@ScaledMetric` pour la largeur, et `lineLimit(nil)` en taille d'accessibilité.

**F45 : Vue Jour : blocs de hauteur fixe qui laissent déborder le texte** · mineur · effort M
[CalendarDayViews.swift:409](WorkTimer/CalendarDayViews.swift:409)
- **Problème :** une session de 1 h ou moins n'a pas assez de place pour son texte, qui déborde du bloc.
- **Correction :** `@ScaledMetric` pour `hourHeight`, et `ViewThatFits` dans les petits blocs.

**F47 : États sélectionnés non annoncés (bandeau de la vue Jour, mode sélection de la liste)** · mineur · effort S
[CalendarView.swift:620](WorkTimer/CalendarView.swift:620)
- **Problème :** il manque `.isSelected` sur le jour choisi et sur les lignes cochées.
- **Correction :** `.accessibilityAddTraits(.isSelected)` et masquer l'image de coche.

**F79 : VoiceOver lit les durées sous la forme « 8h30 » ou « 1:05:30 »** · mineur · effort S
[ChartsSubviews.swift:71](WorkTimer/ChartsSubviews.swift:71)
- **Problème :** la lecture est maladroite en anglais et en allemand, et le chrono peut être lu comme une heure de la journée.
- **Correction :** `Duration.formatted(.units(width: .wide))` pour les libellés VoiceOver.

## Localisation

**F77 : Siri annonce un solde négatif avec une double négation** · mineur · effort S
[SiriShortcuts.swift:195](WorkTimer/SiriShortcuts.swift:195)
- **Problème :** Siri dit « Vous avez -2h15 d'heures à rattraper ».
- **Correction :** passer la valeur absolue, formater la durée pour la voix, et retirer « d'heures » de la phrase.

**F78 : Le format « 8h30 » est codé à la main à une quinzaine d'endroits** · mineur · effort M
[WorkTimeCalculations.swift:54](WorkTimer/WorkTimeCalculations.swift:54)
- **Problème :** la convention française s'applique aussi en anglais et en allemand, et chaque copie doit être corrigée à part.
- **Correction :** une seule fonction de format avec le motif dans le catalogue de traductions (voir F28).

**F80 : La langue des rapports PDF ignore la région** · mineur · effort S
[PDFService+Data.swift:189](WorkTimer/PDFService+Data.swift:189)
- **Problème :** en fr_CH, le PDF écrit « 7,50 » alors que l'app écrit « 7.50 » ; en en_CH, les dates sont au format américain.
- **Correction :** utiliser la langue de l'app avec la région du téléphone.

**F81 : Les rappels gardent la langue du moment où ils ont été programmés** · mineur · effort S
[NotificationService.swift:189](WorkTimer/NotificationService.swift:189)
- **Problème :** après un changement de langue, les rappels restent dans l'ancienne langue tant qu'on ne pointe pas.
- **Correction :** appeler `scheduleNotifications()` au lancement.

**F82 : Pluriels non gérés (« journée(s) », « 0 jours », « 1,0 jours »)** · mineur · effort S
[WorkTimeSettingsSection.swift:350](WorkTimer/WorkTimeSettingsSection.swift:350)
- **Problème :** les formes sont maladroites, et le choix singulier/pluriel est fait à la main dans le PDF.
- **Correction :** variations de pluriel dans `Localizable.xcstrings`, et `.fractionLength(0...1)` pour Siri.

**F83 : Des mots passés en minuscules cassent l'allemand** · mineur · effort S
[WorkTimeSettingsSection.swift:525](WorkTimer/WorkTimeSettingsSection.swift:525)
- **Problème :** « + übertrag » est une faute en allemand. Les jours en minuscules du calendrier sont un choix testé, mais discutable.
- **Correction :** une clé dédiée au lieu de `lowercased()`.

**F84 : Libellés collés à la main avec « : »** · mineur · effort S
[WorkTimeSettingsSection.swift:421](WorkTimer/WorkTimeSettingsSection.swift:421)
- **Problème :** on obtient « Utilisés: 3,0 », et un traducteur ne peut changer ni l'ordre ni la ponctuation.
- **Correction :** une clé complète par phrase, avec l'unité dans la traduction.

**F85 : Tutoiement dans trois textes français, et une faute dans une phrase Siri** · mineur · effort S
[Localizable.xcstrings:17122](WorkTimer/Localizable.xcstrings:17122)
- **Problème :** « tes journées », « tes horaires » et « Vérifie les heures » dans une app qui vouvoie partout ailleurs. La phrase « Combien de congés me reste » est fautive.
- **Correction :** passer ces textes au vouvoiement et écrire « Combien de congés il me reste ».

**F86 : Préréglages d'horaire et aperçu avec séparateur et unité codés en dur** · mineur · effort S
[DisplaySettingsSection.swift:75](WorkTimer/DisplaySettingsSection.swift:75)
- **Problème :** « 37.5h » s'affiche à côté de « 37,5h », et l'aperçu ne correspond pas au format réel de l'app.
- **Correction :** construire les libellés avec `decimalText(...)` et faire produire l'aperçu par la fonction de format partagée.

## Architecture

**F05 : Les intentions Siri ouvrent un second ModelContainer avec CloudKit** · moyen · effort S
[SiriSummaryCacheService.swift:143](WorkTimer/SiriSummaryCacheService.swift:143)
- **Problème :** deux miroirs CloudKit tournent sur le même fichier SQLite dans le même processus, et la configuration est écrite à deux endroits.
- **Correction :** réutiliser d'abord `AppModelContainer.shared`, avec une fabrique unique de conteneur.

**F28 : Formatage des heures recopié une dizaine de fois, avec des arrondis différents** · moyen · effort M
[WorkTimerWidget.swift:62](WorkTimerWidget/WorkTimerWidget.swift:62)
- **Problème :** le widget et le résumé des graphiques ignorent le réglage décimal, et une même valeur peut s'afficher avec 1 minute d'écart.
- **Correction :** un fichier `HoursFormatter.swift` partagé par l'app, le widget et la montre, avec `useDecimalHours` transmis par l'App Group.

**F68 : Aucun point d'écriture central** · moyen · effort L
[HomeTabView.swift:118](WorkTimer/HomeTabView.swift:118)
- **Problème :** la séquence rapprochement → sauvegarde → cache → widget est recopiée dans 8 fichiers, et Diagnostic en oublie des étapes.
- **Correction :** un `WorkDayRepository` (`save`, `delete`, `revision`) qui écoute aussi les changements distants.

**F21 : Beaucoup de code et d'états morts** · mineur · effort S
[CalendarView.swift:816](WorkTimer/CalendarView.swift:816)
- **Problème :** environ 250 lignes inutilisées (`shiftMonth`, `CustomSectionHeader`, `ThemeManager`, `regularHours` à 8 h en dur…).
- **Correction :** supprimer ces symboles, et lancer Periphery une fois.

**F35 : Le DesignSystem contient des jetons inutilisés ou trompeurs** · mineur · effort S
[DesignSystem.swift:11](WorkTimer/DesignSystem.swift:11)
- **Problème :** le commentaire dit « 6pt » pour une valeur de 8, six couleurs ne servent pas, `CardView` est mort, et `dsGlassEffectGroup` ne fait rien dans ChartsView.
- **Correction :** corriger le commentaire, brancher les couleurs ou les supprimer, et retirer le reste.

**F62 : Écran iCloud : boutons factices, tâche de fond inutile, erreurs avalées** · mineur · effort S
[ModernCloudService.swift:179](WorkTimer/ModernCloudService.swift:179)
- **Problème :** « Réinitialiser » et « Restaurer » ne font rien de réel, les `try?` cachent les erreurs, et la tâche `com.mytiempo.sync` est morte.
- **Correction :** retirer ces boutons (ou expliquer que la synchro est automatique), afficher les erreurs, et supprimer la tâche et la branche `sync-changes`.

**F64 : L'export lit les réglages depuis un acteur d'arrière-plan sans protection** · mineur · effort M
[PDFExportView.swift:424](WorkTimer/PDFExportView.swift:424)
- **Problème :** une course de données est possible avec `UserSettings.shared`, mais peu probable.
- **Correction :** copier les réglages dans une structure Sendable sur le MainActor avant d'appeler l'export.

**F69 : Le recalcul du Diagnostic recopie celui des Réglages** · mineur · effort S
[DiagnosticsView.swift:467](WorkTimer/DiagnosticsView.swift:467)
- **Problème :** deux versions qui divergent, sans invalidation du cache ni rafraîchissement du widget.
- **Correction :** faire de `WorkDay.recalculateOvertime` la seule version.

**F70 : StatsCache contient un second moteur de calcul jamais appelé** · mineur · effort S
[StatsCache.swift:233](WorkTimer/StatsCache.swift:233)
- **Problème :** environ 150 lignes de calcul en double, jamais exécutées.
- **Correction :** supprimer `calculateYearlyStats`, `calculateMonthlyStats`, `calculateVacationStats` et les éléments liés.

**F71 : Analytics et CrashReporting sont des coquilles vides, et chaque erreur est journalisée trois fois** · mineur · effort S
[ErrorManager.swift:108](WorkTimer/ErrorManager.swift:108)
- **Problème :** les `logScreenView` ne font rien, et chaque erreur produit un triple journal en Release. Rien n'est envoyé aujourd'hui.
- **Correction :** supprimer les deux fichiers et garder seulement `AppLogger.error`.

**F72 : Contrats entre app, widget et Siri écrits en chaînes en dur** · mineur · effort S
[WorkTimerWidget.swift:27](WorkTimerWidget/WorkTimerWidget.swift:27)
- **Problème :** l'App Group est écrit trois fois, les clés sont recopiées, et deux branches Siri sont mortes.
- **Correction :** un fichier `SharedKeys.swift` partagé et un `enum PendingSiriAction`.

**F73 : NotificationService : état en double, service mélangé avec deux vues** · mineur · effort S
[NotificationService.swift:339](WorkTimer/NotificationService.swift:339)
- **Problème :** six `@State` recopient les réglages, et le fichier mélange planification et interface.
- **Correction :** propriétés stockées avec `didSet`, `@Bindable` dans la vue, et les vues déplacées dans leur propre fichier.

**F74 : Découpage proposé pour les fichiers trop gros** · mineur · effort L
[CalendarView.swift:696](WorkTimer/CalendarView.swift:696)
- **Problème :** CalendarView et WorkDaysListView dépassent 1 000 lignes, et SiriShortcuts mélange 9 intentions et 2 vues.
- **Correction :** extraire `CalendarDataLoader`, les sous-vues et les fichiers Siri séparés.

**F76 : API anciennes à remplacer et nom trompeur** · mineur · effort S
[SyncDetailsView.swift:122](WorkTimer/SyncDetailsView.swift:122)
- **Problème :** `PreviewProvider` avec `NavigationView`, `synchronize()`, `.cornerRadius`, et `CalendarSelectionPreview`, qui est en fait une vue de production.
- **Correction :** `#Preview` avec `NavigationStack`, `.clipShape(.rect(cornerRadius:))`, et renommer en `CalendarDaySummary`.

## Tests et build

**F87 : Catalogues du widget et de la montre non testés** · mineur · effort S
[LocalizationCatalogTests.swift:18](WorkTimerTests/LocalizationCatalogTests.swift:18)
- **Problème :** seul `Bundle.main` est vérifié. L'abréviation « Tg. » de l'app diffère de « T » dans le widget et la montre.
- **Correction :** lire aussi les deux `.xcstrings`, et harmoniser en « Tg. ».

**F91 : Les tests modifient les réglages partagés, liés à iCloud, en parallèle** · mineur · effort M
[WorkTimerTests.swift:2684](WorkTimerTests/WorkTimerTests.swift:2684)
- **Problème :** un test Siri peut échouer au hasard pendant qu'une autre suite change les réglages des congés.
- **Correction :** injecter un `UserSettings(store: nil)`, ou regrouper les deux suites sous un parent `.serialized`.

**F92 : Des tests d'interface réussissent sans rien vérifier et attendent avec sleep** · mineur · effort S
[WorkTimerUITests.swift:85](WorkTimerUITests/WorkTimerUITests.swift:85)
- **Problème :** le sélecteur « plus » ne trouve jamais le bouton, donc le test passe sans rien ouvrir.
- **Correction :** un `accessibilityIdentifier`, `XCTAssertTrue` au lieu de `if`, et des attentes sur un élément au lieu de `sleep`.

**F93 : Tests de performance chronométrés qui ne mesurent pas le code de l'app** · mineur · effort S
[WorkTimerTests.swift:1405](WorkTimerTests/WorkTimerTests.swift:1405)
- **Problème :** ces tests chronomètrent des boucles recopiées dans le test, pas les vraies fonctions de l'app.
- **Correction :** les supprimer, ou utiliser `measure {}` sur les vraies fonctions.

## Sécurité et confidentialité

**F88 : Manifestes de confidentialité manquants pour le widget et la montre** · mineur · effort S
[PrivacyInfo.xcprivacy:18](WorkTimer/PrivacyInfo.xcprivacy:18)
- **Problème :** la raison 1C8F.1 (App Group) manque, et le widget et la montre n'ont pas de manifeste. Les envois passent aujourd'hui, mais ce n'est pas conforme.
- **Correction :** ajouter 1C8F.1, et un `PrivacyInfo.xcprivacy` dans le widget et dans la montre.

**F89 : Dépôt GitHub public avec un script qui pousse tout (git add -A)** · mineur · effort S
[worktimer-auto-push.sh:50](scripts/worktimer-auto-push.sh:50)
- **Problème :** le code et les notes internes sont publics, et le script publierait tout fichier non ignoré. Il n'est programmé nulle part pour l'instant.
- **Correction :** rendre le dépôt privé, utiliser `git add -u`, et compléter le `.gitignore` (`generated_images/`, `*.p12`, `*.mobileprovision`, `.env`…).

**F94 : Restes inutiles dans les entitlements et Info.plist** · mineur · effort S
[WorkTimer.entitlements:20](WorkTimer/WorkTimer.entitlements:20)
- **Problème :** `ubiquity-container-identifiers` ne sert pas, le fichier `WorkTimer.entitlements` à la racine est mort, et il reste une clé de notifications macOS et `NSSiriUsageDescription`.
- **Correction :** retirer ces restes, en gardant CloudKit et le magasin clé-valeur.

## Propositions produit

**F98 : Solde d'heures sup remis à zéro au 1er janvier** · important · effort M
[HomeTabView.swift:198](WorkTimer/HomeTabView.swift:198)
- **Problème :** l'accueil, le widget, la montre et Siri afficheront 0 h le 1er janvier 2027. Un nouvel employé ne peut pas saisir son solde existant.
- **Correction :** un réglage « Solde au… » (date et valeur) et un report automatique d'une année à l'autre, comme pour les congés.

**F14 : La recherche de Journées ne cherche que dans le mois affiché** · moyen · effort M
[WorkDaysListView.swift:518](WorkTimer/WorkDaysListView.swift:518)
- **Problème :** une note saisie il y a trois mois donne « Aucun résultat ».
- **Correction :** quand du texte est saisi, chercher dans tout l'historique (prédicat sur `note`, `fetchLimit`). À défaut, indiquer « dans ce mois ».

**F99 : La réinitialisation efface tous les appareils, et un utilisateur gratuit ne peut pas sauvegarder avant** · moyen · effort S
[SettingsView.swift:493](WorkTimer/SettingsView.swift:493)
- **Problème :** l'alerte ne parle pas d'iCloud, et l'export est réservé à Pro.
- **Correction :** préciser dans l'alerte que tous les appareils sont touchés, et proposer « Exporter d'abord (CSV) » même en gratuit.

**F100 : Balayage complet qui supprime sans confirmation, et pas de bouton Supprimer dans le formulaire** · moyen · effort M
[WorkDaysListView.swift:343](WorkTimer/WorkDaysListView.swift:343)
- **Problème :** la suppression est immédiate et définitive, alors que le calendrier, lui, demande confirmation.
- **Correction :** un bandeau « Annuler » pendant 5 s ou `allowsFullSwipe: false`, et un bouton « Supprimer » dans le formulaire en modification.

**F102 : Les rappels du matin et du soir partent même quand ils ne servent à rien** · moyen · effort M
[NotificationService.swift:186](WorkTimer/NotificationService.swift:186)
- **Problème :** les rappels arrivent même pendant le chrono, en congé ou un jour férié.
- **Correction :** programmer des notifications ponctuelles pour les 7 prochains jours, recalculées à chaque ouverture et saisie, en sautant congés et fériés.

**F108 : Saisir des congés sur une période en une seule fois** · moyen · effort M
[AddEditWorkDayView.swift:234](WorkTimer/AddEditWorkDayView.swift:234)
- **Problème :** deux semaines de vacances demandent 10 saisies.
- **Correction :** un interrupteur « Plusieurs jours » avec date de fin, qui saute les fériés et les jours déjà saisis, plus un bouton + dans VacationsView.

**F33 : États vides sans bouton d'action (Statistiques)** · mineur · effort S
[StatsView.swift:62](WorkTimer/StatsView.swift:62)
- **Problème :** le texte invite à ajouter une journée sans donner de bouton pour le faire. C'était déjà signalé le 18/11.
- **Correction :** passer `actionTitle` et une action qui ouvre la saisie, comme dans Journées.

**F104 : La montre propose toujours 8h-17h avec 1 h de pause** · mineur · effort S
[WatchAddDayView.swift:14](WorkTimerWatch/WatchAddDayView.swift:14)
- **Problème :** l'iPhone reprend les dernières heures saisies, la montre non.
- **Correction :** envoyer les dernières heures dans le contexte de `pushSummary`.

**F105 : Pointer par Siri est réservé à Pro, alors que le chrono est gratuit ailleurs** · mineur · effort S
[SiriShortcuts.swift:139](WorkTimer/SiriShortcuts.swift:139)
- **Problème :** le bouton Action démarre le chrono, mais Siri refuse « Arrivée » à un utilisateur gratuit.
- **Correction :** rendre Arrivée et Départ gratuits, et garder Pro pour les résumés et l'ajout rapide.

**F106 : La feuille d'heures et l'export s'ouvrent sur la période en cours, souvent vide** · mineur · effort S
[TimesheetExportView.swift:19](WorkTimer/TimesheetExportView.swift:19)
- **Problème :** en début de mois, il faut revenir en arrière à chaque envoi.
- **Correction :** ouvrir sur le mois précédent jusqu'au 10, ou sur la semaine précédente si la semaine en cours est vide.

**F107 : Pas de badge Pro sur les exports PDF/CSV, paywall générique** · mineur · effort S
[ExportSettingsSection.swift:52](WorkTimer/ExportSettingsSection.swift:52)
- **Problème :** toucher « Mensuel » ou « Annuel » ouvre un écran d'achat sans prévenir.
- **Correction :** un badge Pro sur ces boutons, et passer au paywall la fonction demandée.

**F109 : Afficher l'heure où l'objectif du jour sera atteint** · mineur · effort S
[LiveTimerCard.swift:131](WorkTimer/LiveTimerCard.swift:131)
- **Problème :** l'app ne répond pas à « Quand ai-je fini aujourd'hui ? », alors que les données existent.
- **Correction :** afficher « Objectif atteint à 17:12 » sous le compteur, aussi dans le widget et sur la montre.

**F110 : Corriger l'heure d'arrivée d'un chrono lancé en retard** · mineur · effort S
[LiveTimerCard.swift:85](WorkTimer/LiveTimerCard.swift:85)
- **Problème :** on ne peut pas modifier le début pendant une session (seulement après l'arrêt).
- **Correction :** rendre « Démarré à » touchable, ajouter `adjustStart(to:)`, et proposer « il y a 5/10/15 min ».

**F112 : Pointer directement depuis la notification** · mineur · effort S
[NotificationService.swift:236](WorkTimer/NotificationService.swift:236)
- **Problème :** les notifications n'ont aucune action, il faut ouvrir l'app.
- **Correction :** des catégories « Pointer l'arrivée » et « Pointer le départ », traitées par TimerIntentHandler.

---

## Plan proposé

**Lot 1 : corrections rapides (effort S, gros effet)**
- Données faussées : F96, F48, F51, F90, F60, F49 (règle des absences à décider).
- Synchro et cohérence : F01, F05, F11, F12.
- Visuel et accessibilité : F22, F23, F24, F36.
- Divers : F99 (texte de l'alerte et export gratuit), F88.

**Lot 2 : chantier moyen**
- F98 : solde de départ et report annuel, à livrer avant le 1er janvier.
- F06, F50 et F68 : point d'écriture central et écoute d'iCloud.
- F28, F78, F79 et F86 : une fonction de format des heures partagée.
- Autres : F59, F14, F97, F100, F102, F108, F32, F40, F38.

**Lot 3 : plus tard**
- Bugs rares : F52, F54, F55, F56, F57, F101.
- Données : F61, F63, F65, F67.
- Performance : F04, F07, F08, F09, F13.
- Graphique et accessibilité : F17, F18, F25, F26, F27, F29, F30, F31, F103, F34, F37, F39, F41 à F45, F47.
- Localisation : F77, F80 à F85.
- Architecture : F21, F35, F62, F64, F69 à F74, F76.
- Tests et sécurité : F87, F89, F91 à F94.
- Produit : F33, F104 à F107, F109, F110, F112.

## Points écartés

- **F02** (cache vidé à l'ouverture de Statistiques) : coût négligeable, et ce vidage compense l'absence d'écoute d'iCloud.
- **F03** (widget rechargé au retour dans l'app) : un rechargement au premier plan ne compte pas dans le budget WidgetKit.
- **F10** (déplacer une journée vers une autre année) : cas rare, coût invisible.
- **F15** (copie du calendrier par cellule) : micro-optimisation, coût de l'ordre de la microseconde.
- **F16** (grilles de la vue Année) : les déclencheurs cités ne se produisent pas dans cette vue.
- **F19** (chrono reconstruit chaque seconde) : c'est le rôle normal de TimelineView, avec une portée très réduite.
- **F20** (accueil relu à chaque apparition) : requêtes limitées, et ce rechargement gère le passage de minuit.
- **F46** (animation du premier lancement) : la vue visée est du code mort ; la vraie vue respecte déjà « Réduire les animations ».
- **F53** (solde de vacances jamais négatif) : règle voulue, documentée et testée ; au mieux une suggestion produit.
- **F58** (« Répartition des journées ») : le titre dit déjà « saisies », point corrigé depuis l'audit du 18/11.
- **F66** (champ hérité `isDeleted`) : aucun effet réel, et la correction demanderait une migration risquée.
- **F75** (avertissements de concurrence Swift 5) : les écritures passent déjà par le MainActor, aucune course démontrée.
- **F95** (exports dans le dossier temporaire) : ce dossier n'est jamais sauvegardé et reste dans le bac à sable de l'app.
- **F111** (dupliquer une journée) : le formulaire se pré-remplit déjà avec les dernières heures.
