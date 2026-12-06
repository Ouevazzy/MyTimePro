import Foundation

class WorkTimeCalculations {
    static func calculateTotalHours(startTime: Date, endTime: Date, breakDuration: TimeInterval) -> Double {
        let workedTime = max(0, endTime.timeIntervalSince(startTime) - breakDuration)
        return workedTime / 3600.0 // Convertir les secondes en heures
    }

    static func calculateOvertimeHours(totalHours: Double, standardHours: Double) -> Double {
        return totalHours - standardHours
    }

    /// Version des règles de `dailyOvertimeSeconds`. À incrémenter à chaque changement
    /// de résultat : la réconciliation complète au lancement ne tourne qu'une fois par
    /// version, pour éviter que des appareils de versions différentes se réécrivent
    /// les soldes en boucle via iCloud.
    /// 2 : travail + vacances/férié, maladie sans perte, compensation + demi-journée.
    static let dailyOvertimeRulesVersion = 2

    /// Calcule le solde d'une date complète, et non celui d'une entrée isolée.
    /// La cible quotidienne n'est donc déduite qu'une seule fois, même lorsque
    /// plusieurs plages de travail existent le même jour.
    static func dailyOvertimeSeconds(
        from entries: [WorkDay],
        calendar: Calendar = .current,
        expectedDailyHours: ((Date) -> Double)? = nil
    ) -> Int {
        let activeEntries = entries.filter { !$0.isDeleted }
        guard let referenceDate = activeEntries.first?.date else { return 0 }

        let workedEntries = activeEntries.filter {
            ($0.type == .work || $0.type == .training) && $0.totalHours > 0
        }
        let standardSeconds = Int(round(
            (expectedDailyHours?(referenceDate)
                ?? UserSettings.shared.expectedDailyHours(for: referenceDate, calendar: calendar)) * 3600
        ))

        let halfDays = min(2, activeEntries.filter { $0.type == .halfDayVacation }.count)
        let reducedTarget = Int((Double(standardSeconds) * (1 - Double(halfDays) / 2)).rounded())

        if !workedEntries.isEmpty {
            let workedSeconds = Int(round(
                workedEntries.reduce(0.0) { $0 + $1.totalHours } * 3600
            ))
            // Vacances ou férié d'une journée entière le même jour : aucune cible,
            // tout le travail effectué compte en heures supplémentaires.
            if activeEntries.contains(where: { $0.type == .vacation || $0.type == .holiday }) {
                return workedSeconds
            }
            // Maladie le même jour : on ne perd jamais d'heures, seul l'excédent compte.
            if activeEntries.contains(where: { $0.type == .sickLeave }) {
                return max(0, workedSeconds - reducedTarget)
            }
            return workedSeconds - reducedTarget
        }

        // Compensation : une demi-journée de vacances le même jour réduit la cible de moitié.
        if activeEntries.contains(where: { $0.type == .compensatory }) {
            return -reducedTarget
        }

        return 0
    }
    
    /// Formate un intervalle de temps en secondes au format heures-minutes (« 7h30 »).
    static func formattedTimeInterval(_ interval: TimeInterval) -> String {
        hoursMinutesText(totalMinutes: HoursFormatter.roundedMinutes(seconds: interval))
    }

    /// Texte « 7h05 » pour un nombre entier de minutes. Le signe « - » n'apparaît
    /// que si la valeur arrondie est négative (jamais « -0h00 »).
    /// Délègue au formateur partagé (HoursFormatter), motif traduit selon la langue.
    static func hoursMinutesText(totalMinutes: Int) -> String {
        HoursFormatter.hoursMinutesText(totalMinutes: totalMinutes)
    }

    /// Texte « 7h05 » pour une durée en heures, arrondie à la minute avant découpage.
    static func hoursMinutesText(hours: Double) -> String {
        hoursMinutesText(totalMinutes: HoursFormatter.roundedMinutes(hours: hours))
    }

    // MARK: - Display Formatters
    // Helpers partagés par l'app pour afficher des heures/secondes en respectant
    // le réglage décimal/heures-minutes. Tous délèguent à HoursFormatter.

    /// Formateur configuré avec le réglage d'affichage courant.
    static func hoursFormatter(fractionDigits: Int = 2) -> HoursFormatter {
        HoursFormatter(useDecimalHours: UserSettings.shared.useDecimalHours, fractionDigits: fractionDigits)
    }

    /// Format heures (Double) — arrondi à la minute la plus proche.
    /// Utilisé par HomeTabView et StatsView.
    static func formattedHoursRounded(_ hours: Double) -> String {
        hoursFormatter().string(hours: hours)
    }

    /// Format secondes (Int) — arrondi à la minute la plus proche.
    /// Utilisé par HomeTabView et StatsView.
    static func formattedSecondsRounded(_ seconds: Int) -> String {
        hoursFormatter().string(seconds: seconds)
    }

    /// Solde signé (« +1h30 », « -0h45 », « 0h00 ») selon le réglage d'affichage.
    static func formattedSignedSecondsRounded(_ seconds: Int) -> String {
        hoursFormatter().string(seconds: seconds, signed: true)
    }

    /// Format heures (Double) — arrondi à la minute avant découpage (nom conservé
    /// pour les appelants : la troncature perdait une minute sur des durées exactes).
    /// Utilisé par WorkDaysListView.MonthlyStatsHeader et le calendrier.
    static func formattedHoursTruncated(_ hours: Double) -> String {
        formattedHoursRounded(hours)
    }

    /// Format secondes (Int) — arrondi à la minute, comme les heures affichées à côté,
    /// pour que la durée et le solde d'une même ligne restent cohérents.
    /// Utilisé par WorkDaysListView.MonthlyStatsHeader.
    static func formattedSecondsTruncated(_ seconds: Int) -> String {
        formattedSecondsRounded(seconds)
    }

    /// Jours de congé convertis en heures selon l'horaire journalier standard
    /// (une décimale en mode décimal). Remplace les copies de l'accueil, des
    /// statistiques et des congés.
    static func formattedDaysAsHours(_ days: Double) -> String {
        hoursFormatter(fractionDigits: 1).string(hours: days * UserSettings.shared.standardDailyHours)
    }

    /// Libellé VoiceOver long (« 8 heures et 30 minutes ») pour des heures.
    static func spokenHours(_ hours: Double) -> String {
        HoursFormatter.spokenText(hours: hours)
    }

    /// Libellé VoiceOver long pour des secondes.
    static func spokenSeconds(_ seconds: Int) -> String {
        HoursFormatter.spokenText(seconds: Double(seconds))
    }

    /// Libellé long signé (« +12 heures et 30 minutes ») pour VoiceOver et Siri :
    /// « 12:30 h » serait lu comme une heure de la journée. Sans signe si la valeur
    /// s'arrondit à zéro minute.
    static func spokenSignedSeconds(_ seconds: Int) -> String {
        let minutes = HoursFormatter.roundedMinutes(seconds: Double(seconds))
        let sign = minutes > 0 ? "+" : (minutes < 0 ? "-" : "")
        return sign + HoursFormatter.spokenText(totalMinutes: abs(minutes))
    }

    /// Somme les statistiques visibles du tableau de bord en ignorant les entrées supprimées.
    static func activePeriodStats(from workDays: [WorkDay]) -> (totalHours: Double, overtimeSeconds: Int) {
        activePeriodStats(from: workDays) { _ in true }
    }

    /// Somme les statistiques actives dans une fenêtre [startDate, endDate).
    static func activePeriodStats(from workDays: [WorkDay], startDate: Date, endDate: Date) -> (totalHours: Double, overtimeSeconds: Int) {
        activePeriodStats(from: workDays) { day in
            day.date >= startDate && day.date < endDate
        }
    }

    private static func activePeriodStats(
        from workDays: [WorkDay],
        where isIncluded: (WorkDay) -> Bool
    ) -> (totalHours: Double, overtimeSeconds: Int) {
        var totalHours = 0.0
        var overtimeSeconds = 0

        for day in workDays {
            guard !day.isDeleted else { continue }
            guard isIncluded(day) else { continue }
            totalHours += day.totalHours
            overtimeSeconds += day.overtimeSeconds
        }

        return (totalHours, overtimeSeconds)
    }
}

struct VacationCalculations {
    // ✅ Perf: une seule passe for (filtre + accumulation simultanés).
    // Avant: filter() puis reduce() = 2 passes. Après: 1 seule passe.
    static func usedVacationDays(in year: Int, workDays: [WorkDay]) -> Double {
        let calendar = Calendar.current
        var total = 0.0
        for day in workDays {
            guard !day.isDeleted else { continue }
            guard calendar.component(.year, from: day.date) == year else { continue }
            switch day.type {
            case .vacation:        total += 1.0
            case .halfDayVacation: total += 0.5
            default: break
            }
        }
        return total
    }

    /// Calcule le report (solde d'entrée) pour l'année cible.
    /// Définition: solde disponible au 1er janvier de l'année `year`.
    /// Récurrence: carry(y0) = initial, puis pour chaque année y in [startYear, year-1]
    /// carry(y+1) = max(0, carry(y) + droits(y) - utilise(y))
    static func carryoverDays(for year: Int, workDays: [WorkDay], annualEntitlement: Double) -> Double {
        let settings = UserSettings.shared
        let calendar = Calendar.current
        let startYear = calendar.component(.year, from: settings.vacationStartDate)

        // Aucune donnée avant l'année de début
        if year <= startYear {
            // Le report d'entrée pour l'année de début est le solde initial saisi par l'utilisateur
            return settings.initialVacationDays
        }

        // Construire le report en partant de l'année de début jusqu'à l'année précédente
        var carry: Double = settings.initialVacationDays

        for y in startYear..<(year) {
            let usedInYear = usedVacationDays(in: y, workDays: workDays)
            // Pour l'année de début : le solde initial représente TOUT ce qui était disponible
            // (pas de droits supplémentaires à ajouter)
            // Pour les années suivantes : ajouter les droits annuels complets
            let entitlementForYear: Double = (y == startYear) ? 0 : annualEntitlement
            carry = max(0, carry + entitlementForYear - usedInYear)
        }

        return carry
    }
    
    /// Calcule les droits proratisés en fonction de la date de début dans l'année
    static func calculateProRatedEntitlement(startDate: Date, annualEntitlement: Double) -> Double {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: startDate)
        
        // Début et fin de l'année
        guard let yearStart = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let yearEnd = calendar.date(from: DateComponents(year: year, month: 12, day: 31)) else {
            return annualEntitlement
        }
        
        // Calculer le nombre de jours restants dans l'année à partir de la date de début
        // Ajouter 1 jour pour inclure le jour de début
        let remainingDays = yearEnd.timeIntervalSince(startDate) + 86400 // +1 jour
        let totalYearDays = yearEnd.timeIntervalSince(yearStart) + 86400 // +1 jour
        
        let proportion = remainingDays / totalYearDays
        return annualEntitlement * proportion
    }

    /// Statistiques pour une année donnée incluant le report depuis les années précédentes.
    static func remainingStats(for year: Int, workDays: [WorkDay], annualEntitlement: Double) -> (used: Double, remaining: Double, carryIn: Double) {
        let settings = UserSettings.shared
        let calendar = Calendar.current
        let startYear = calendar.component(.year, from: settings.vacationStartDate)
        
        let used = usedVacationDays(in: year, workDays: workDays)
        let carryIn = carryoverDays(for: year, workDays: workDays, annualEntitlement: annualEntitlement)
        
        // Calculer les droits pour l'année en cours
        let currentYearEntitlement: Double
        if year == startYear {
            // Pour l'année de début : le solde initial (carryIn) contient DÉJÀ tout ce qui était disponible
            // Pas de droits supplémentaires à ajouter
            currentYearEntitlement = 0
        } else if year < startYear {
            // Pour les années antérieures à l'année de début, pas de droits
            currentYearEntitlement = 0
        } else {
            // Pour les années après l'année de début, droits complets
            currentYearEntitlement = annualEntitlement
        }
        
        let remaining = max(0, carryIn + currentYearEntitlement - used)
        return (used, remaining, carryIn)
    }
}
