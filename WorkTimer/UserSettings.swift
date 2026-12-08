import SwiftUI
import SwiftData

@Observable
final class UserSettings {
    
    // MARK: - Singleton
    static let shared = UserSettings(store: .default)
    
    // MARK: - iCloud Store
    private let iCloudStore: NSUbiquitousKeyValueStore?
    
    // MARK: - Enum pour les clés
    private enum Keys {
        static let weeklyHours = "weeklyHours"
        static let workingDays = "workingDays"
        static let standardDailyHours = "standardDailyHours"
        static let dailyHoursByWeekday = "dailyHoursByWeekday"
        static let useCustomDailyHours = "useCustomDailyHours"
        static let annualVacationDays = "annualVacationDays"
        
        static let useDecimalHours = "useDecimalHours"
        static let hourlyRate = "hourlyRate"
        static let showLiveTimer = "showLiveTimer"
        static let holidayRegionID = "holidayRegionID"
        static let excludedHolidays = "excludedHolidays"
        static let hasLaunchedBefore = "hasLaunchedBefore"
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
        
        static let lastStartTimeInterval = "lastStartTimeInterval"
        static let lastEndTimeInterval   = "lastEndTimeInterval"
        static let lastBreakDuration     = "lastBreakDuration"
        
        // Nouvelles clés pour la gestion des vacances
        static let vacationStartDate = "vacationStartDate"
        /// Date d'engagement déduite des journées (jamais réglée par l'utilisateur).
        /// Clé à part : elle ne peut jamais remplacer une date choisie par l'utilisateur.
        static let vacationStartSeed = "vacationStartDate.seed"
        static let initialVacationDays = "initialVacationDays"
        /// Solde d'heures sup de départ (heures, peut être négatif).
        static let initialOvertimeHours = "initialOvertimeHours"
        /// Date du solde d'heures sup de départ (absente : avant la première entrée).
        static let initialOvertimeDate = "initialOvertimeDate"
    }
    
    private struct PreviousContract: Codable {
        let endDay: Int // Exclusive local calendar date, YYYYMMDD.
        let hours: [Double]
        let rate: Double
    }

    private var previousContracts: [PreviousContract] = []
    private static let historyKey = "workContractHistory.v1"

    private func dayKey(_ date: Date, calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
    }

    var latestContractStart: Date {
        guard let key = previousContracts.last?.endDay else { return .distantPast }
        return Calendar.current.date(from: DateComponents(year: key / 10000, month: key / 100 % 100, day: key % 100)) ?? .distantPast
    }

    /// Modifie l'horaire ou le taux à partir de `date`. Les jours d'avant gardent
    /// l'ancien contrat. Seule exception, le tout premier réglage (aucun historique),
    /// valable dès aujourd'hui ou avant, quand aucune journée n'existe avant `date`
    /// (`hasEntriesBefore`) : il n'y a
    /// alors rien à protéger, et ce réglage vaut aussi pour les journées saisies
    /// ensuite sur les jours passés. Un historique existant est toujours prolongé,
    /// même si les journées ne sont pas encore arrivées d'iCloud sur cet appareil.
    func editContract(effective date: Date, hasEntriesBefore: (Date) -> Bool = { _ in true }, _ edit: () -> Void) {
        let key = dayKey(date)
        guard key >= (previousContracts.last?.endDay ?? 0) else { return }
        func hours() -> [Double] {
            (0..<7).map { Self.expectedHours(weekdayIndex: $0, useCustom: useCustomDailyHours,
                dailyHours: dailyHoursByWeekday, workingDays: workingDays, standardDailyHours: standardDailyHours) }
        }
        let previous = PreviousContract(endDay: key, hours: hours(), rate: hourlyRate)
        edit()
        guard previous.hours != hours() || previous.rate != hourlyRate else { return }
        // Date d'effet future : le contrat actuel vaut jusque-là, il est toujours gardé.
        guard !previousContracts.isEmpty || key > dayKey(Date()) || hasEntriesBefore(date) else { return }
        if previousContracts.last?.endDay != key {
            previousContracts.append(previous)
            if let data = try? JSONEncoder().encode(previousContracts) {
                iCloudStore?.set(data, forKey: Self.historyKey)
            }
        }
    }

    func hourlyRate(for date: Date) -> Double {
        let key = dayKey(date)
        return previousContracts.first { key < $0.endDay }?.rate ?? hourlyRate
    }

    // MARK: - Paramètres de temps de travail
    var weeklyHours: Double {
        didSet {
            iCloudStore?.set(weeklyHours, forKey: Keys.weeklyHours)
            updateDailyHours()
        }
    }
    
    var workingDays: [Bool] {
        didSet {
            guard workingDays != oldValue else { return }
            do {
                let encoded = try JSONEncoder().encode(workingDays)
                iCloudStore?.set(encoded, forKey: Keys.workingDays)
            } catch {
                AppLogger.error("Failed to encode workingDays", category: AppLogger.general, error: error)
            }
            updateDailyHours()
        }
    }
    
    var standardDailyHours: Double {
        didSet {
            iCloudStore?.set(standardDailyHours, forKey: Keys.standardDailyHours)
        }
    }

    /// Heures cibles par jour de la semaine (index 0 = lundi … 6 = dimanche).
    /// Source de vérité quand `useCustomDailyHours == true`. 0 = jour non travaillé.
    var dailyHoursByWeekday: [Double] {
        didSet {
            let normalized = Self.normalizedWeek(dailyHoursByWeekday)
            if normalized != dailyHoursByWeekday {
                dailyHoursByWeekday = normalized
                return
            }
            guard dailyHoursByWeekday != oldValue else { return }
            if let encoded = try? JSONEncoder().encode(dailyHoursByWeekday) {
                iCloudStore?.set(encoded, forKey: Keys.dailyHoursByWeekday)
            }
            if useCustomDailyHours { syncDerivedFromDailyHours() }
        }
    }

    /// Active la saisie d'heures cibles différentes selon le jour de la semaine.
    var useCustomDailyHours: Bool {
        didSet {
            guard useCustomDailyHours != oldValue else { return }
            iCloudStore?.set(useCustomDailyHours, forKey: Keys.useCustomDailyHours)
            if useCustomDailyHours {
                syncDerivedFromDailyHours()
            } else {
                updateDailyHours()
            }
        }
    }
    
    var annualVacationDays: Int {
        didSet {
            iCloudStore?.set(annualVacationDays, forKey: Keys.annualVacationDays)
        }
    }
    
    // MARK: - Paramètres de gestion des vacances
    var vacationStartDate: Date {
        didSet {
            guard writesVacationStartDate else { return }
            iCloudStore?.set(vacationStartDate.timeIntervalSince1970, forKey: Keys.vacationStartDate)
        }
    }
    /// Faux pendant qu'on applique une valeur déduite (seed) ou par défaut : seule
    /// une date choisie par l'utilisateur est écrite sous `Keys.vacationStartDate`.
    @ObservationIgnored private var writesVacationStartDate = true

    /// Change la date en mémoire sans l'écrire comme choix de l'utilisateur.
    private func applyVacationStartDate(_ date: Date) {
        writesVacationStartDate = false
        vacationStartDate = date
        writesVacationStartDate = true
    }
    
    var initialVacationDays: Double {
        didSet {
            iCloudStore?.set(initialVacationDays, forKey: Keys.initialVacationDays)
        }
    }

    // MARK: - Solde d'heures supplémentaires
    /// Solde d'heures sup reporté d'un ancien suivi ou de l'employeur (heures,
    /// négatif si des heures restent à rattraper). Il s'ajoute aux soldes des
    /// entrées pour former le solde cumulé (voir OvertimeBalance).
    var initialOvertimeHours: Double {
        didSet {
            guard initialOvertimeHours != oldValue else { return }
            iCloudStore?.set(initialOvertimeHours, forKey: Keys.initialOvertimeHours)
        }
    }

    /// Jour auquel le solde de départ est arrêté (« Solde au… »), début du jour.
    /// Seules les entrées des jours suivants s'y ajoutent. `nil` : solde à la veille
    /// de la première entrée, toutes les entrées s'y ajoutent.
    var initialOvertimeDate: Date? {
        didSet {
            guard initialOvertimeDate != oldValue else { return }
            if let initialOvertimeDate {
                iCloudStore?.set(initialOvertimeDate.timeIntervalSince1970, forKey: Keys.initialOvertimeDate)
            } else {
                iCloudStore?.removeObject(forKey: Keys.initialOvertimeDate)
            }
        }
    }

    /// Solde de départ en secondes, arrondi.
    var initialOvertimeSeconds: Int {
        OvertimeBalance.initialSeconds(hours: initialOvertimeHours)
    }
    
    // MARK: - Préférences d'affichage
    var useDecimalHours: Bool {
        didSet {
            iCloudStore?.set(useDecimalHours, forKey: Keys.useDecimalHours)
        }
    }

    // MARK: - Rémunération
    /// Taux horaire brut. 0 = désactivé (aucun calcul de rémunération affiché).
    var hourlyRate: Double {
        didSet {
            iCloudStore?.set(hourlyRate, forKey: Keys.hourlyRate)
        }
    }

    /// Affiche la carte chronomètre sur l'accueil. L'utilisateur peut la masquer
    /// s'il saisit uniquement ses heures à la main.
    var showLiveTimer: Bool {
        didSet {
            iCloudStore?.set(showLiveTimer, forKey: Keys.showLiveTimer)
        }
    }
    
    /// Région des jours fériés suisses (`SwissHolidayRegion.rawValue`), vide si aucune.
    var holidayRegionID: String {
        didSet {
            iCloudStore?.set(holidayRegionID, forKey: Keys.holidayRegionID)
        }
    }

    /// Fériés que l'employeur n'accorde pas (`SwissHoliday.rawValue`), pour tous
    /// les cantons : l'app les traite comme des jours normaux.
    var excludedHolidays: Set<SwissHoliday> {
        didSet {
            iCloudStore?.set(excludedHolidays.map(\.rawValue).sorted(), forKey: Keys.excludedHolidays)
        }
    }

    // MARK: - État de l'application
    var hasCompletedOnboarding: Bool {
        didSet {
            iCloudStore?.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding)
        }
    }
    
    // MARK: - Dernières heures utilisées
    var lastStartTime: Date {
        get {
            let timeInterval = iCloudStore?.double(forKey: Keys.lastStartTimeInterval) ?? 0
            return timeInterval == 0 ? defaultStartTime : Date(timeIntervalSince1970: timeInterval)
        }
        set {
            iCloudStore?.set(newValue.timeIntervalSince1970, forKey: Keys.lastStartTimeInterval)
        }
    }
    
    var lastEndTime: Date {
        get {
            let timeInterval = iCloudStore?.double(forKey: Keys.lastEndTimeInterval) ?? 0
            return timeInterval == 0 ? defaultEndTime : Date(timeIntervalSince1970: timeInterval)
        }
        set {
            iCloudStore?.set(newValue.timeIntervalSince1970, forKey: Keys.lastEndTimeInterval)
        }
    }

    /// Dernière durée de pause utilisée (en secondes). Par défaut 3600 (1h).
    var lastBreakDuration: TimeInterval {
        get {
            let value = iCloudStore?.double(forKey: Keys.lastBreakDuration) ?? 0
            return value > 0 ? value : 3600
        }
        set {
            iCloudStore?.set(newValue, forKey: Keys.lastBreakDuration)
        }
    }
    
    // MARK: - Constantes par défaut
    private let defaultWeeklyHours: Double = 41.0
    private let defaultWorkingDays: [Bool] = [true, true, true, true, true, false, false]
    private let defaultDailyHours: Double = 8.0
    private let defaultDailyHoursByWeekday: [Double] = [8.2, 8.2, 8.2, 8.2, 8.2, 0, 0]
    private let defaultVacationDays: Int = 25
    /// 1er janvier de l'année du lancement : valeur en mémoire tant que la date
    /// d'engagement n'est pas enregistrée (voir seedVacationStartDateIfMissing).
    private let defaultVacationStartDate: Date
    private let defaultInitialVacationDays: Double = 0.0
    private let defaultInitialOvertimeHours: Double = 0.0

    private var defaultStartTime: Date {
        Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
    }

    private var defaultEndTime: Date {
        Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: Date()) ?? Date()
    }
    
    // MARK: - Initialisation privée (Singleton)
    /// - Parameter now: date du lancement (année de la date d'engagement par défaut), injectable pour les tests.
    init(store: NSUbiquitousKeyValueStore?, now: Date = Date()) {
        self.iCloudStore = store
        let calendar = Calendar.current
        // Midi, comme la valeur déduite (voir seedVacationStartDateIfMissing).
        self.defaultVacationStartDate = calendar.date(from: DateComponents(
            year: calendar.component(.year, from: now), month: 1, day: 1, hour: 12)) ?? now
        self.weeklyHours         = defaultWeeklyHours
        self.workingDays         = defaultWorkingDays
        self.standardDailyHours  = defaultDailyHours
        self.dailyHoursByWeekday = defaultDailyHoursByWeekday
        self.useCustomDailyHours = false
        self.annualVacationDays  = defaultVacationDays
        self.vacationStartDate   = defaultVacationStartDate
        self.initialVacationDays = defaultInitialVacationDays
        self.initialOvertimeHours = defaultInitialOvertimeHours
        self.initialOvertimeDate = nil
        self.useDecimalHours     = false
        self.hourlyRate          = 0.0
        self.showLiveTimer       = true
        self.holidayRegionID     = ""
        self.excludedHolidays    = []
        self.hasCompletedOnboarding = false

        // Charger les valeurs sauvegardées d'iCloud
        loadFromiCloud()
        
        // Mettre à jour standardDailyHours en conséquence
        updateDailyHours()
        
        // Observer les changements iCloud depuis d'autres appareils
        guard let iCloudStore else { return }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(iCloudStoreDidChangeExternally(_:)),
            name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: iCloudStore
        )

        // iOS 26: synchronize() supprimé — le système gère la sync automatiquement
    }
    
    // MARK: - Méthodes privées
    private func loadFromiCloud() {
        guard let iCloudStore else { return }
        previousContracts = iCloudStore.data(forKey: Self.historyKey)
            .flatMap { try? JSONDecoder().decode([PreviousContract].self, from: $0) } ?? []
        // Setters also maintain derived values. Capture all inputs before any
        // setter can overwrite the custom weekday hours during startup.
        let stored = iCloudStore.dictionaryRepresentation
        let savedWeek = (stored[Keys.dailyHoursByWeekday] as? Data).flatMap {
            try? JSONDecoder().decode([Double].self, from: $0)
        }
        if let value = stored[Keys.weeklyHours] as? Double { weeklyHours = value }
        if let data = stored[Keys.workingDays] as? Data,
           let decoded = try? JSONDecoder().decode([Bool].self, from: data), decoded.count == 7 {
            workingDays = decoded
        }
        if let value = stored[Keys.standardDailyHours] as? Double { standardDailyHours = value }
        useCustomDailyHours = stored[Keys.useCustomDailyHours] as? Bool ?? false
        if useCustomDailyHours, let savedWeek {
            dailyHoursByWeekday = Self.normalizedWeek(savedWeek)
            syncDerivedFromDailyHours()
        }

        if iCloudStore.object(forKey: Keys.annualVacationDays) != nil {
            let raw = Int(iCloudStore.longLong(forKey: Keys.annualVacationDays))
            self.annualVacationDays = max(0, min(365, raw))
        }
        
        // Charger la date de début des vacances
        if iCloudStore.object(forKey: Keys.vacationStartDate) != nil {
            let timeInterval = iCloudStore.double(forKey: Keys.vacationStartDate)
            self.vacationStartDate = Date(timeIntervalSince1970: timeInterval)
        } else if iCloudStore.object(forKey: Keys.vacationStartSeed) != nil {
            // Jamais réglée par l'utilisateur : date déduite des journées.
            applyVacationStartDate(Date(timeIntervalSince1970: iCloudStore.double(forKey: Keys.vacationStartSeed)))
        }
        // Jamais réglée : rien n'est écrit ici. L'année dépend des journées saisies,
        // enregistrée par seedVacationStartDateIfMissing une fois la base ouverte.
        
        // Charger les jours de vacances initiaux
        if iCloudStore.object(forKey: Keys.initialVacationDays) != nil {
            self.initialVacationDays = iCloudStore.double(forKey: Keys.initialVacationDays)
        }

        // Charger le solde d'heures sup de départ
        if iCloudStore.object(forKey: Keys.initialOvertimeHours) != nil {
            let value = iCloudStore.double(forKey: Keys.initialOvertimeHours)
            self.initialOvertimeHours = value.isFinite ? value : defaultInitialOvertimeHours
        }
        if iCloudStore.object(forKey: Keys.initialOvertimeDate) != nil {
            let timeInterval = iCloudStore.double(forKey: Keys.initialOvertimeDate)
            self.initialOvertimeDate = timeInterval.isFinite ? Date(timeIntervalSince1970: timeInterval) : nil
        } else {
            self.initialOvertimeDate = nil
        }
        
        self.useDecimalHours = iCloudStore.bool(forKey: Keys.useDecimalHours)
        if iCloudStore.object(forKey: Keys.hourlyRate) != nil {
            self.hourlyRate = max(0, iCloudStore.double(forKey: Keys.hourlyRate))
        }
        if iCloudStore.object(forKey: Keys.showLiveTimer) != nil {
            self.showLiveTimer = iCloudStore.bool(forKey: Keys.showLiveTimer)
        }
        self.holidayRegionID = iCloudStore.string(forKey: Keys.holidayRegionID) ?? ""
        let excluded = Set((iCloudStore.array(forKey: Keys.excludedHolidays) as? [String] ?? [])
            .compactMap(SwissHoliday.init(rawValue:)))
        if excluded != excludedHolidays { self.excludedHolidays = excluded }
        self.hasCompletedOnboarding = iCloudStore.bool(forKey: Keys.hasCompletedOnboarding)
    }
    
    /// Clés réécrites à chaque saisie, sans effet sur les rappels ni sur les résumés.
    private static let lastUsedKeys: Set<String> = [
        Keys.lastStartTimeInterval, Keys.lastEndTimeInterval, Keys.lastBreakDuration
    ]

    @objc private func iCloudStoreDidChangeExternally(_ notification: Notification) {
        let changedKeys = notification.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
        let affectsOutputs = changedKeys.map { !Set($0).isSubset(of: Self.lastUsedKeys) } ?? true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.loadFromiCloud()
            self.updateDailyHours()
            guard self === UserSettings.shared else { return }
            MainActor.assumeIsolated {
                // Avant le premier téléchargement d'iCloud, le système ignore nos
                // écritures : si la date d'engagement manque encore, on l'enregistre
                // à nouveau. Présente (valeur d'un autre appareil), elle l'emporte.
                if let container = AppModelContainer.shared {
                    self.seedVacationStartDateIfMissing(using: container.mainContext)
                }
                if affectsOutputs { Self.refreshDependentOutputs() }
            }
        }
    }

    // MARK: - Date d'engagement jamais réglée

    private static let isTestProcess =
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || ProcessInfo.processInfo.arguments.contains("UI_TESTING")

    /// Année du 1er janvier enregistré comme date d'engagement quand l'utilisateur
    /// ne l'a jamais réglée.
    ///
    /// Avant la 1.8.3, la date par défaut suivait l'année civile : une ancienne
    /// version affichait donc, en dernier, l'année où l'utilisateur s'est servi de
    /// l'app pour la dernière fois. La 1.8.3 sort en décembre 2026 : quiconque a
    /// des données voyait au moins 2026. D'où la règle : s'il existe une journée
    /// (de n'importe quel type) avant le 1er janvier de l'année en cours, l'année de
    /// la plus récente, au moins 2026 et au plus l'année en cours ; sinon l'année
    /// en cours (nouvelle installation).
    static func seedVacationStartYear(latestEntryBeforeCurrentYear: Date?, now: Date,
                                      calendar: Calendar = .current) -> Int {
        let currentYear = calendar.component(.year, from: now)
        guard let latest = latestEntryBeforeCurrentYear else { return currentYear }
        return min(currentYear, max(2026, calendar.component(.year, from: latest)))
    }

    /// Enregistre une fois la date d'engagement (1er janvier, voir
    /// seedVacationStartYear) si la clé manque dans iCloud. Ne fait rien si elle
    /// existe : réglée par l'utilisateur ou déjà enregistrée par un appareil.
    func seedVacationStartDateIfMissing(latestEntryBeforeCurrentYear: Date?, now: Date = Date()) {
        guard !hasStoredVacationStartDate else { return }
        let calendar = Calendar.current
        let year = Self.seedVacationStartYear(latestEntryBeforeCurrentYear: latestEntryBeforeCurrentYear,
                                              now: now, calendar: calendar)
        // Midi plutôt que minuit : la date est stockée comme un instant absolu, et
        // l'année est relue dans le fuseau de chaque appareil. À midi, un appareil
        // réglé jusqu'à 11 h plus à l'ouest ou à l'est lit toujours la même année.
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1, hour: 12)) else { return }
        // Sous une clé à part : un appareil en retard sur iCloud peut au pire remplacer
        // une autre valeur déduite, jamais une date réglée par l'utilisateur.
        iCloudStore?.set(start.timeIntervalSince1970, forKey: Keys.vacationStartSeed)
        applyVacationStartDate(start)
    }

    /// Date d'engagement déjà connue : choisie par l'utilisateur ou déjà déduite.
    private var hasStoredVacationStartDate: Bool {
        iCloudStore?.object(forKey: Keys.vacationStartDate) != nil
            || iCloudStore?.object(forKey: Keys.vacationStartSeed) != nil
    }

    /// Même chose, en cherchant la dernière journée d'avant l'année en cours dans
    /// `context`. En cas d'erreur de lecture, rien n'est enregistré : nouvel essai
    /// au prochain lancement.
    func seedVacationStartDateIfMissing(using context: ModelContext, now: Date = Date()) {
        guard !hasStoredVacationStartDate else { return }
        // Pendant les tests, la base est vide et en mémoire : ne rien écrire dans le
        // vrai stockage iCloud du simulateur, partagé avec l'app publiée.
        if self === UserSettings.shared && Self.isTestProcess { return }
        do {
            let latest = try Self.latestEntryDate(beforeYearOf: now, in: context)
            // Base vide (nouvel appareil dont les journées arrivent encore d'iCloud,
            // ou vraie nouvelle installation) : rien n'est déduit pour l'instant, la
            // date reste en mémoire et un prochain lancement la déduira des journées.
            if latest == nil, try Self.isEmpty(context) { return }
            seedVacationStartDateIfMissing(latestEntryBeforeCurrentYear: latest, now: now)
        } catch {
            AppLogger.error("Lecture des journées impossible pour la date d'engagement",
                            category: AppLogger.data, error: error)
        }
    }

    static func isEmpty(_ context: ModelContext) throws -> Bool {
        var descriptor = FetchDescriptor<WorkDay>(predicate: #Predicate { !$0.isDeleted })
        descriptor.fetchLimit = 1
        return try context.fetchCount(descriptor) == 0
    }

    /// Date de la plus récente journée non supprimée (tout type) d'avant le
    /// 1er janvier de l'année de `now`, ou nil s'il n'y en a pas.
    static func latestEntryDate(beforeYearOf now: Date, in context: ModelContext,
                                calendar: Calendar = .current) throws -> Date? {
        guard let startOfYear = calendar.dateInterval(of: .year, for: now)?.start else { return nil }
        var descriptor = FetchDescriptor<WorkDay>(
            predicate: #Predicate { !$0.isDeleted && $0.date < startOfYear },
            sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first?.date
    }

    /// Réglage changé sur un autre appareil (solde de départ, horaire, fériés,
    /// format des heures) : replanifie les rappels et rafraîchit Siri, le widget et
    /// la montre, comme au passage au premier plan. Rien n'est réécrit dans iCloud.
    @MainActor
    private static func refreshDependentOutputs() {
        NotificationService.shared.scheduleNotifications()
        if let container = AppModelContainer.shared {
            SiriSummaryCacheService().refresh(using: container.mainContext)
        }
    }
    
    private func updateDailyHours() {
        let workingDaysCount = workingDays.filter { $0 }.count
        if workingDaysCount > 0 {
            standardDailyHours = weeklyHours / Double(workingDaysCount)
        } else {
            standardDailyHours = 0
        }

        // En mode uniforme, refléter la valeur calculée sur chaque jour travaillé
        // pour que l'éditeur « par jour » démarre sur l'horaire réel de l'utilisateur.
        if !useCustomDailyHours {
            let mirrored = workingDays.map { $0 ? standardDailyHours : 0 }
            let normalized = Self.normalizedWeek(mirrored)
            if dailyHoursByWeekday != normalized {
                dailyHoursByWeekday = normalized
            }
        }
    }

    /// En mode « par jour », recale les valeurs dérivées (jours travaillés, total
    /// hebdomadaire et moyenne quotidienne) à partir des heures saisies par jour.
    private func syncDerivedFromDailyHours() {
        let week = Self.normalizedWeek(dailyHoursByWeekday)
        let newWorkingDays = week.map { $0 > 0 }
        if workingDays != newWorkingDays {
            workingDays = newWorkingDays
        }
        let total = week.reduce(0, +)
        if weeklyHours != total {
            weeklyHours = total
        } else {
            updateDailyHours()
        }
    }

    /// Garantit un tableau de 7 valeurs comprises entre 0 et 24 heures.
    static func normalizedWeek(_ values: [Double]) -> [Double] {
        var week = values.map { value -> Double in
            guard value.isFinite else { return 0 }
            return max(0, min(24, value))
        }
        if week.count < 7 {
            week.append(contentsOf: Array(repeating: 0, count: 7 - week.count))
        } else if week.count > 7 {
            week = Array(week.prefix(7))
        }
        return week
    }

    /// Index de jour de semaine façon app : 0 = lundi … 6 = dimanche. Pur, testable.
    static func weekdayIndex(for date: Date, calendar: Calendar = .current) -> Int {
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 1 ? 6 : weekday - 2
    }

    /// Décision pure des heures attendues pour un index de jour donné.
    /// Extraite pour être testable sans l'état du singleton.
    static func expectedHours(
        weekdayIndex index: Int,
        useCustom: Bool,
        dailyHours: [Double],
        workingDays: [Bool],
        standardDailyHours: Double
    ) -> Double {
        guard index >= 0 && index < 7 else { return 0 }
        if useCustom {
            return normalizedWeek(dailyHours)[index]
        }
        guard index < workingDays.count else { return 0 }
        return workingDays[index] ? standardDailyHours : 0
    }

    /// Heures de travail attendues pour la date donnée, selon le mode actif.
    /// Comportement identique au précédent en mode uniforme.
    func expectedDailyHours(for date: Date, calendar: Calendar = .current) -> Double {
        let key = dayKey(date, calendar: calendar)
        if let previous = previousContracts.first(where: { key < $0.endDay }) {
            return previous.hours[Self.weekdayIndex(for: date, calendar: calendar)]
        }
        return Self.expectedHours(
            weekdayIndex: Self.weekdayIndex(for: date, calendar: calendar),
            useCustom: useCustomDailyHours,
            dailyHours: dailyHoursByWeekday,
            workingDays: workingDays,
            standardDailyHours: standardDailyHours
        )
    }
    
    // MARK: - Méthodes publiques
    func resetToDefaults() {
        previousContracts = []
        iCloudStore?.removeObject(forKey: Self.historyKey)
        weeklyHours = defaultWeeklyHours
        workingDays = defaultWorkingDays
        standardDailyHours = defaultDailyHours
        useCustomDailyHours = false
        dailyHoursByWeekday = defaultDailyHoursByWeekday
        annualVacationDays = defaultVacationDays
        // Comme une nouvelle installation : plus de date enregistrée, elle sera
        // déduite des prochaines journées.
        iCloudStore?.removeObject(forKey: Keys.vacationStartDate)
        iCloudStore?.removeObject(forKey: Keys.vacationStartSeed)
        applyVacationStartDate(defaultVacationStartDate)
        initialVacationDays = defaultInitialVacationDays
        initialOvertimeHours = defaultInitialOvertimeHours
        initialOvertimeDate = nil
        useDecimalHours = false
        hourlyRate = 0.0
        showLiveTimer = true
        holidayRegionID = ""
        excludedHolidays = []
        hasCompletedOnboarding = false
        lastStartTime = defaultStartTime
        lastEndTime = defaultEndTime
        lastBreakDuration = 3600

        // iOS 26: synchronize() supprimé — le système gère la sync automatiquement
        updateDailyHours()
    }
    
    func updateLastUsedTimes(start: Date?, end: Date?, breakDuration: TimeInterval? = nil) {
        if let start {
            lastStartTime = start
        }
        if let end {
            lastEndTime = end
        }
        if let breakDuration {
            lastBreakDuration = breakDuration
        }
    }
    
    /// Indique si le calcul de rémunération est actif (taux horaire défini).
    var isHourlyRateEnabled: Bool { hourlyRate > 0 }

    /// Formate un montant dans la devise locale (séparée du taux horaire,
    /// réutilisable pour bonus, gains, etc.).
    func formatCurrency(_ amount: Double) -> String {
        amount.formatted(.currency(code: Locale.current.currency?.identifier ?? "EUR")
            .precision(.fractionLength(0...2)))
    }

    /// Heures selon le réglage d'affichage, via le formateur partagé
    /// (arrondi à la minute, « 7.50 h » ou « 7h30 »).
    func formatHours(_ hours: Double) -> String {
        HoursFormatter(useDecimalHours: useDecimalHours).string(hours: hours)
    }
}
