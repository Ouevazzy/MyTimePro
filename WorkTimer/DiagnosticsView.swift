import SwiftUI
import SwiftData

/// Vue de diagnostic pour vérifier les calculs d'heures et de congés
struct DiagnosticsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \WorkDay.date, order: .reverse) private var workDays: [WorkDay]

    @State private var selectedYear: Int
    @State private var showingExportAlert = false
    @State private var diagnosticReport = ""
    @State private var showingRecalculateAlert = false
    @State private var showingRecalculateResult = false
    @State private var recalculateResultMessage = ""
    // Résultats calculés une fois par année choisie (et après une modification),
    // au lieu d'être refaits à chaque rendu.
    @State private var dataRevision = 0
    @State private var yearStats = YearStatistics.empty
    @State private var vacationCalculation = VacationCalc.empty
    @State private var carryoverHistory: [CarryoverEntry] = []
    @State private var hoursVerification = HoursCheck(fromWorkDays: 0, recalculated: 0)
    @State private var duplicateEntries: [DuplicateGroup] = []
    
    let settings = UserSettings.shared
    
    private var availableYears: [Int] {
        let currentYear = Calendar.current.component(.year, from: Date())
        return Array((currentYear - 5)...(currentYear + 1))
    }
    
    init() {
        let currentYear = Calendar.current.component(.year, from: Date())
        _selectedYear = State(initialValue: currentYear)
    }
    
    var body: some View {
        NavigationStack {
            List {
                // Section Paramètres
                Section {
                    configurationRow("diagnostics.config.startDate".localized, value: formatDate(settings.vacationStartDate))
                    configurationRow("diagnostics.vacation.initial".localized, value: "diagnostics.days.decimal2".localized(settings.initialVacationDays))
                    configurationRow("diagnostics.config.annual".localized, value: "diagnostics.days.count".localized(settings.annualVacationDays))
                    configurationRow("diagnostics.config.weeklyHours".localized, value: (settings.weeklyHours).decimalText(1) + " h")
                    configurationRow("diagnostics.config.dailyHours".localized, value: (settings.standardDailyHours).decimalText(2) + " h")
                } header: {
                    Label("diagnostics.config.header".localized, systemImage: "gearshape")
                }
                
                // Section Sélection d'année
                Section {
                    Picker("diagnostics.year".localized, selection: $selectedYear) {
                        ForEach(availableYears, id: \.self) { year in
                            Text(String(year)).tag(year)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Label("diagnostics.selection.header".localized, systemImage: "calendar")
                }
                
                // Section Statistiques de l'année
                Section {
                    let stats = yearStats
                    
                    diagnosticRow("diagnostics.stats.totalEntries".localized, value: "\(stats.totalEntries)", icon: "doc.text", color: .blue)
                    diagnosticRow("diagnostics.stats.deletedEntries".localized, value: "\(stats.deletedEntries)", icon: "trash", color: .red)
                    diagnosticRow("diagnostics.stats.activeEntries".localized, value: "\(stats.activeEntries)", icon: "checkmark.circle", color: .green)
                    
                    Divider()
                    
                    diagnosticRow("diagnostics.stats.workDays".localized, value: "\(stats.workDays)", icon: "briefcase", color: .blue)
                    diagnosticRow("diagnostics.stats.totalHours".localized, value: formatHours(stats.totalHours), icon: "clock", color: .blue)
                    diagnosticRow("diagnostics.stats.overtime".localized, value: formatSeconds(stats.overtimeSeconds), icon: "clock.badge.exclamationmark", color: stats.overtimeSeconds >= 0 ? .green : .red)
                    
                    Divider()
                    
                    diagnosticRow("diagnostics.stats.fullVacation".localized, value: "\(stats.vacationDays)", icon: "sun.max", color: .orange)
                    diagnosticRow("diagnostics.stats.halfDays".localized, value: "\(stats.halfVacationDays)", icon: "sun.min", color: .orange)
                    diagnosticRow("diagnostics.stats.totalVacation".localized, value: "diagnostics.days.short1".localized(stats.totalVacationDays), icon: "sun.max.fill", color: .orange)
                    diagnosticRow("diagnostics.stats.sickDays".localized, value: "\(stats.sickDays)", icon: "cross.case", color: .red)
                    diagnosticRow("diagnostics.stats.holidays".localized, value: "\(stats.holidays)", icon: "star", color: .yellow)
                    diagnosticRow("diagnostics.stats.compensatory".localized, value: "\(stats.compensatoryDays)", icon: "arrow.2.squarepath", color: .green)
                    
                } header: {
                    Label("\("diagnostics.stats.header".localized) \(String(selectedYear))", systemImage: "chart.bar")
                }
                
                // Section Calcul des congés détaillé
                Section {
                    let vacationCalc = vacationCalculation
                    
                    VStack(alignment: .leading, spacing: 8) {
                        Text("diagnostics.vacation.calculation".localized)
                            .font(.headline)
                        
                        if vacationCalc.isStartYear {
                            calculationStep("diagnostics.vacation.initial".localized, value: vacationCalc.carryIn, color: .purple)
                            calculationStep("diagnostics.vacation.used".localized, value: -vacationCalc.used, color: .orange)
                            Divider()
                            calculationStep("diagnostics.vacation.remaining".localized, value: vacationCalc.remaining, color: vacationCalc.remaining > 0 ? .green : .red, bold: true)
                        } else {
                            calculationStep("diagnostics.vacation.carryIn".localized, value: vacationCalc.carryIn, color: .purple)
                            calculationStep("diagnostics.vacation.entitlement".localized, value: vacationCalc.annual, color: .blue)
                            calculationStep("diagnostics.vacation.used".localized, value: -vacationCalc.used, color: .orange)
                            Divider()
                            calculationStep("diagnostics.vacation.remaining".localized, value: vacationCalc.remaining, color: vacationCalc.remaining > 0 ? .green : .red, bold: true)
                        }
                    }
                    .padding(.vertical, 8)
                    
                } header: {
                    Label("\("diagnostics.vacation.header".localized) \(String(selectedYear))", systemImage: "function")
                }
                
                // Section Détail du report par année
                Section {
                    ForEach(carryoverHistory, id: \.year) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(String(entry.year))
                                    .font(.headline)
                                Spacer()
                                Text("diagnostics.history.remaining".localized(entry.remaining))
                                    .foregroundStyle(entry.remaining > 0 ? .green : .red)
                            }
                            
                            HStack {
                                if entry.isStartYear {
                                    Text("diagnostics.history.initial".localized((entry.carryIn).decimalText(1)))
                                } else {
                                    Text("diagnostics.history.carry".localized((entry.carryIn).decimalText(1), (entry.entitlement).decimalText(1)))
                                }
                                Text("diagnostics.history.used".localized((entry.used).decimalText(1)))
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Label("diagnostics.history.header".localized, systemImage: "clock.arrow.circlepath")
                }
                
                // Section Vérification des heures
                Section {
                    let hoursCheck = hoursVerification
                    
                    diagnosticRow("diagnostics.hours.calculated".localized, value: formatHours(hoursCheck.fromWorkDays), icon: "doc.text", color: .blue)
                    diagnosticRow("diagnostics.hours.recalculated".localized, value: formatHours(hoursCheck.recalculated), icon: "arrow.triangle.2.circlepath", color: .blue)
                    
                    let difference = abs(hoursCheck.fromWorkDays - hoursCheck.recalculated)
                    let isMatching = difference < 0.01
                    
                    HStack {
                        Image(systemName: isMatching ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(isMatching ? .green : .orange)
                        Text(isMatching ? "diagnostics.hours.matching".localized : "diagnostics.hours.differenceValue".localized(formatHours(difference)))
                            .foregroundStyle(isMatching ? .green : .orange)
                    }
                    
                } header: {
                    Label("diagnostics.hours.header".localized, systemImage: "checkmark.shield")
                }
                
                // Section Détection des doublons
                Section {
                    let duplicates = duplicateEntries
                    
                    if duplicates.isEmpty {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text("diagnostics.duplicates.none".localized)
                                .foregroundStyle(.green)
                        }
                    } else {
                        diagnosticRow("diagnostics.duplicates.datesCount".localized, value: "\(duplicates.count)", icon: "exclamationmark.triangle.fill", color: .orange)
                        diagnosticRow("diagnostics.duplicates.entriesCount".localized, value: "\(duplicates.reduce(0) { $0 + $1.entries.count })", icon: "doc.on.doc", color: .orange)
                        
                        ForEach(duplicates, id: \.dateString) { duplicate in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Image(systemName: "calendar.badge.exclamationmark")
                                        .foregroundStyle(.orange)
                                    Text(duplicate.dateString)
                                        .fontWeight(.semibold)
                                    Spacer()
                                    Text("diagnostics.duplicates.entriesBadge".localized(duplicate.entries.count))
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2)
                                        .background(Color.orange.opacity(0.2))
                                        .clipShape(Capsule())
                                }
                                
                                ForEach(duplicate.entries, id: \.id) { entry in
                                    HStack {
                                        Text("• \(entry.type.displayName)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        if entry.type.isWorkDay, let start = entry.startTime, let end = entry.endTime {
                                            Text("\(formatTime(start)) - \(formatTime(end))")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                    }
                                    .padding(.leading, 24)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                } header: {
                    Label("\("diagnostics.duplicates.header".localized) \(String(selectedYear))", systemImage: "doc.on.doc")
                }
                
                // Section Outils de correction
                Section {
                    Button(action: { showingRecalculateAlert = true }) {
                        Label("diagnostics.recalculate.allYear".localized(String(selectedYear)), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .foregroundStyle(.orange)
                    
                    Text("diagnostics.recalculate.description".localized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Label("diagnostics.tools.header".localized, systemImage: "wrench.and.screwdriver")
                }
                
                // Bouton d'export
                Section {
                    Button(action: generateReport) {
                        Label("diagnostics.export.report".localized, systemImage: "doc.badge.gearshape")
                    }
                } header: {
                    Label("diagnostics.export.header".localized, systemImage: "square.and.arrow.up")
                }
            }
            .navigationTitle("diagnostics.title".localized)
            .navigationBarTitleDisplayMode(.inline)
            .task(id: RefreshKey(year: selectedYear, revision: dataRevision)) {
                refreshResults()
            }
            .onReceive(NotificationCenter.default.publisher(for: .workDaysDidChange)) { _ in
                dataRevision += 1
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("action.close".localized) {
                        dismiss()
                    }
                }
            }
            .alert("diagnostics.report.generated.title".localized, isPresented: $showingExportAlert) {
                Button("OK", role: .cancel) { }
                Button("diagnostics.report.copy".localized) {
                    UIPasteboard.general.string = diagnosticReport
                }
            } message: {
                Text("diagnostics.report.copyQuestion".localized)
            }
            .alert("diagnostics.recalculate.title".localized, isPresented: $showingRecalculateAlert) {
                Button("action.cancel".localized, role: .cancel) { }
                Button("diagnostics.recalculate.confirm".localized, role: .destructive) {
                    recalculateAllHours()
                }
            } message: {
                Text("diagnostics.recalculate.confirmMessage".localized(String(selectedYear)))
            }
            .alert("diagnostics.recalculate.completed.title".localized, isPresented: $showingRecalculateResult) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(recalculateResultMessage)
            }
        }
    }
    
    // MARK: - Calculs

    private struct RefreshKey: Hashable {
        let year: Int
        let revision: Int
    }

    /// Recalcule tous les résultats de l'écran : un tri par année, puis un
    /// seul passage pour le report des congés (VacationLedger).
    private func refreshResults() {
        let calendar = Calendar.current
        let selectedYearWorkDays = workDays.filter {
            calendar.component(.year, from: $0.date) == selectedYear
        }
        let activeSelectedYearWorkDays = selectedYearWorkDays.filter { !$0.isDeleted }

        yearStats = makeYearStats(all: selectedYearWorkDays, active: activeSelectedYearWorkDays)
        hoursVerification = makeHoursVerification(active: activeSelectedYearWorkDays)
        duplicateEntries = makeDuplicateEntries(active: activeSelectedYearWorkDays)

        let ledger = VacationLedger(
            workDays: workDays,
            settings: .current(calendar: calendar),
            calendar: calendar
        )
        let selected = ledger.stats(for: selectedYear)
        vacationCalculation = VacationCalc(
            isStartYear: selected.isStartYear,
            carryIn: selected.carryIn,
            annual: selected.entitlement,
            used: selected.used,
            remaining: selected.remaining
        )

        let startYear = ledger.settings.startYear
        let currentYear = calendar.component(.year, from: Date())
        carryoverHistory = startYear <= currentYear
            ? ledger.years(startYear...currentYear).map {
                CarryoverEntry(
                    year: $0.year,
                    isStartYear: $0.isStartYear,
                    carryIn: $0.carryIn,
                    entitlement: $0.entitlement,
                    used: $0.used,
                    remaining: $0.remaining
                )
            }
            : []
    }

    private func makeYearStats(all yearWorkDays: [WorkDay], active activeWorkDays: [WorkDay]) -> YearStatistics {
        // Même règle que les autres écrans : le travail et les anciennes formations.
        let workedDays = activeWorkDays.filter { $0.type.countsAsWorkedTime }

        return YearStatistics(
            totalEntries: yearWorkDays.count,
            deletedEntries: yearWorkDays.count - activeWorkDays.count,
            activeEntries: activeWorkDays.count,
            workDays: Set(
                workedDays.map { Calendar.current.startOfDay(for: $0.date) }
            ).count,
            totalHours: workedDays.reduce(0) { $0 + $1.totalHours },
            overtimeSeconds: activeWorkDays.reduce(0) { $0 + $1.overtimeSeconds },
            vacationDays: activeWorkDays.filter { $0.type == .vacation }.count,
            halfVacationDays: activeWorkDays.filter { $0.type == .halfDayVacation }.count,
            totalVacationDays: activeWorkDays.reduce(0.0) { total, day in
                switch day.type {
                case .vacation: return total + 1
                case .halfDayVacation: return total + 0.5
                default: return total
                }
            },
            sickDays: activeWorkDays.filter { $0.type == .sickLeave }.count,
            holidays: activeWorkDays.filter { $0.type == .holiday }.count,
            compensatoryDays: activeWorkDays.filter { $0.type == .compensatory }.count
        )
    }
    
    private func makeHoursVerification(active activeWorkDays: [WorkDay]) -> HoursCheck {
        let yearWorkDays = activeWorkDays.filter { $0.type == .work }

        // Heures stockées dans les WorkDay
        let storedHours = yearWorkDays.reduce(0.0) { $0 + $1.totalHours }
        
        // Heures recalculées à partir des données brutes
        var recalculated = 0.0
        for workDay in yearWorkDays {
            if let start = workDay.startTime, let end = workDay.endTime {
                let worked = end.timeIntervalSince(start) - workDay.breakDuration
                recalculated += worked / 3600.0
            }
        }
        
        return HoursCheck(fromWorkDays: storedHours, recalculated: recalculated)
    }
    
    /// Détecte les entrées en double pour la même date
    private func makeDuplicateEntries(active yearWorkDays: [WorkDay]) -> [DuplicateGroup] {
        // Grouper par date et type (jour uniquement, sans l'heure)
        var grouped: [String: [WorkDay]] = [:]
        for workDay in yearWorkDays {
            let key = "\(Self.duplicateKeyFormatter.string(from: workDay.date)):\(workDay.type.rawValue):\(workDay.startTime?.timeIntervalSince1970 ?? 0):\(workDay.endTime?.timeIntervalSince1970 ?? 0):\(workDay.breakDuration):\(workDay.bonusAmount):\(workDay.note ?? "")"
            grouped[key, default: []].append(workDay)
        }
        
        // Ne garder que les groupes avec plus d'une entrée
        let duplicates = grouped
            .filter { $0.value.count > 1 }
            .map { (key, entries) -> DuplicateGroup in
                let dateKey = key.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
                let displayDate = Self.duplicateKeyFormatter.date(from: dateKey) ?? Date()
                return DuplicateGroup(
                    dateString: Self.mediumDateFormatter.string(from: displayDate),
                    entries: entries.sorted { $0.createdAt < $1.createdAt }
                )
            }
            .sorted { $0.dateString < $1.dateString }
        
        return duplicates
    }
    
    // MARK: - Helper Views
    
    private func configurationRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .fontWeight(.medium)
        }
    }
    
    private func diagnosticRow(_ title: String, value: String, icon: String, color: Color) -> some View {
        HStack {
            Image(systemName: icon)
                .foregroundStyle(color)
                .frame(width: 24)
            Text(title)
            Spacer()
            Text(value)
                .fontWeight(.medium)
                .foregroundStyle(color)
        }
    }
    
    private func calculationStep(_ label: String, value: Double, color: Color, bold: Bool = false) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text("diagnostics.days.short2".localized(value))
                .foregroundStyle(color)
                .fontWeight(bold ? .bold : .regular)
        }
    }
    
    // MARK: - Helper Methods
    
    private func formatDate(_ date: Date) -> String {
        Self.mediumDateFormatter.string(from: date)
    }
    
    private func formatHours(_ hours: Double) -> String {
        WorkTimeCalculations.hoursMinutesText(hours: hours)
    }
    
    private func formatSeconds(_ seconds: Int) -> String {
        WorkTimeCalculations.formattedTimeInterval(Double(seconds))
    }
    
    private func formatTime(_ date: Date) -> String {
        Self.shortTimeFormatter.string(from: date)
    }
    
    /// Recalcul de l'année affichée : même implémentation que les Réglages
    /// (WorkDay.recalculateOvertime), puis invalidation des stats et rafraîchissement
    /// de Siri, du widget et de la montre par WorkDayRepository.
    private func recalculateAllHours() {
        do {
            let result = try WorkDayRepository(modelContext: modelContext)
                .recalculateOvertime(year: selectedYear)

            recalculateResultMessage = Self.recalculateResultText(
                examined: result.examinedCount,
                updated: result.updatedCount,
                before: formatSeconds(result.overtimeBefore),
                after: formatSeconds(result.overtimeAfter),
                difference: formatSeconds(result.overtimeAfter - result.overtimeBefore)
            )
        } catch {
            recalculateResultMessage = "diagnostics.recalculate.saveError".localized(error.localizedDescription)
        }

        showingRecalculateResult = true
    }

    /// Message du recalcul : une clé par compteur, chacune au singulier ou au pluriel
    /// selon sa valeur (« 1 modifiée », « 41 inchangées »), puis le solde avant/après.
    /// `bundle` et `locale` : langue du texte (tests) ; par défaut, celle de l'app.
    static func recalculateResultText(
        examined: Int,
        updated: Int,
        before: String,
        after: String,
        difference: String,
        bundle: Bundle = .main,
        locale: Locale = .current
    ) -> String {
        func text(_ key: String, _ arguments: CVarArg...) -> String {
            String(format: bundle.localizedString(forKey: key, value: nil, table: nil), locale: locale, arguments: arguments)
        }
        return [
            text("diagnostics.recalculate.result.processed", examined),
            text("diagnostics.recalculate.result.changed", updated),
            text("diagnostics.recalculate.result.unchanged", examined - updated),
            "",
            text("diagnostics.recalculate.result.overtime", before, after, difference)
        ].joined(separator: "\n")
    }

    private static let mediumDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.locale = .autoupdatingCurrent
        return formatter
    }()

    private static let shortTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.locale = .autoupdatingCurrent
        return formatter
    }()

    private static let duplicateKeyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
    
    private func generateReport() {
        let day = "diagnostics.unit.dayShort".localized
        let rule = "═══════════════════════════════════════"
        var lines = [
            rule,
            "diagnostics.report.title".localized,
            "diagnostics.report.generatedOn".localized(formatDate(Date())),
            rule,
            "",
            "diagnostics.config.header".localized,
            "─────────────",
            "\("diagnostics.config.startDate".localized): \(formatDate(settings.vacationStartDate))",
            "\("diagnostics.vacation.initial".localized): \("diagnostics.days.decimal2".localized(settings.initialVacationDays))",
            "\("diagnostics.config.annual".localized): \("diagnostics.days.count".localized(settings.annualVacationDays))",
            "\("diagnostics.config.weeklyHours".localized): \((settings.weeklyHours).decimalText(1))h",
            "\("diagnostics.config.dailyHours".localized): \((settings.standardDailyHours).decimalText(2))h"
        ]

        // Ajouter les stats pour chaque année
        for entry in carryoverHistory {
            let startMark = entry.isStartYear ? " " + "diagnostics.report.startYear".localized : ""
            lines += ["", "diagnostics.report.year".localized(String(entry.year)) + startMark, "─────────────"]
            if entry.isStartYear {
                lines += [
                    "\("diagnostics.vacation.initial".localized): \((entry.carryIn).decimalText(2)) \(day)",
                    "\("diagnostics.report.used".localized): \((entry.used).decimalText(2)) \(day)",
                    "\("diagnostics.report.remaining".localized): \((entry.remaining).decimalText(2)) \(day)"
                ]
            } else {
                lines += [
                    "\("diagnostics.vacation.carryIn".localized): \((entry.carryIn).decimalText(2)) \(day)",
                    "\("diagnostics.vacation.entitlement".localized): \((entry.entitlement).decimalText(2)) \(day)",
                    "\("diagnostics.vacation.used".localized): \((entry.used).decimalText(2)) \(day)",
                    "\("diagnostics.vacation.remaining".localized): \((entry.remaining).decimalText(2)) \(day)"
                ]
            }
        }

        lines += ["", "", rule, "diagnostics.report.end".localized, rule]

        diagnosticReport = lines.joined(separator: "\n")
        showingExportAlert = true
    }
}

// MARK: - Supporting Types

private struct YearStatistics {
    static let empty = YearStatistics(
        totalEntries: 0, deletedEntries: 0, activeEntries: 0, workDays: 0, totalHours: 0,
        overtimeSeconds: 0, vacationDays: 0, halfVacationDays: 0, totalVacationDays: 0,
        sickDays: 0, holidays: 0, compensatoryDays: 0
    )

    let totalEntries: Int
    let deletedEntries: Int
    let activeEntries: Int
    let workDays: Int
    let totalHours: Double
    let overtimeSeconds: Int
    let vacationDays: Int
    let halfVacationDays: Int
    let totalVacationDays: Double
    let sickDays: Int
    let holidays: Int
    let compensatoryDays: Int
}

private struct VacationCalc {
    static let empty = VacationCalc(isStartYear: false, carryIn: 0, annual: 0, used: 0, remaining: 0)

    let isStartYear: Bool
    let carryIn: Double
    let annual: Double
    let used: Double
    let remaining: Double
}

private struct CarryoverEntry {
    let year: Int
    let isStartYear: Bool
    let carryIn: Double
    let entitlement: Double
    let used: Double
    let remaining: Double
}

private struct HoursCheck {
    let fromWorkDays: Double
    let recalculated: Double
}

private struct DuplicateGroup {
    let dateString: String
    let entries: [WorkDay]
}

// MARK: - Preview

#Preview {
    DiagnosticsView()
        .modelContainer(for: WorkDay.self, inMemory: true)
}

