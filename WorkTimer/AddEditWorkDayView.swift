import SwiftUI
import SwiftData
import UIKit

enum WorkDayFormValidationIssue: Equatable {
    case dateTooFarInFuture
    case dateTooFarInPast
    case noteTooLong
    case negativeBonus
    case missingTimes
    case invalidDuration
    case breakTooLong
    case noNetHours

    var localizedMessage: String {
        switch self {
        case .dateTooFarInFuture:
            return "workDay.validation.dateTooFarInFuture".localized
        case .dateTooFarInPast:
            return "workDay.validation.dateTooFarInPast".localized
        case .noteTooLong:
            return "workDay.validation.noteTooLong".localized
        case .negativeBonus:
            return "workDay.validation.negativeBonus".localized
        case .missingTimes:
            return "workDay.validation.missingTimes".localized
        case .invalidDuration:
            return "workDay.validation.invalidDuration".localized
        case .breakTooLong:
            return "workDay.validation.breakTooLong".localized
        case .noNetHours:
            return "workDay.validation.noNetHours".localized
        }
    }
}

struct WorkDayFormDraft {
    let date: Date
    let type: WorkDayType
    let startTime: Date
    let endTime: Date
    /// Durée de la pause en secondes, telle qu'enregistrée dans `WorkDay.breakDuration`.
    let breakSeconds: TimeInterval
    let bonusAmount: Double
    let note: String
    /// La fin tombe le lendemain de `date` (session de nuit).
    var endsNextDay = false
    var calendar = Calendar.current

    init(
        date: Date,
        type: WorkDayType,
        startTime: Date,
        endTime: Date,
        breakSeconds: TimeInterval,
        bonusAmount: Double,
        note: String,
        endsNextDay: Bool = false,
        calendar: Calendar = .current
    ) {
        self.date = date
        self.type = type
        self.startTime = startTime
        self.endTime = endTime
        self.breakSeconds = breakSeconds
        self.bonusAmount = bonusAmount
        self.note = note
        self.endsNextDay = endsNextDay
        self.calendar = calendar
    }

    /// Pause donnée comme une heure du jour (« 01:00 » = 1 h). Elle est lue en heures
    /// et minutes, pas en écart depuis minuit, qui varie d'une heure les jours de
    /// changement d'heure.
    init(
        date: Date,
        type: WorkDayType,
        startTime: Date,
        endTime: Date,
        breakDuration: Date,
        bonusAmount: Double,
        note: String,
        endsNextDay: Bool = false,
        calendar: Calendar = .current
    ) {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: breakDuration)
        let seconds = (parts.hour ?? 0) * 3600 + (parts.minute ?? 0) * 60 + (parts.second ?? 0)
        self.init(
            date: date,
            type: type,
            startTime: startTime,
            endTime: endTime,
            breakSeconds: TimeInterval(seconds),
            bonusAmount: bonusAmount,
            note: note,
            endsNextDay: endsNextDay,
            calendar: calendar
        )
    }

    var normalizedDate: Date {
        calendar.startOfDay(for: date)
    }

    var trimmedNote: String? {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var normalizedStartTime: Date? {
        guard type.isWorkDay else { return nil }
        return Self.time(startTime, on: normalizedDate, calendar: calendar)
    }

    var normalizedEndTime: Date? {
        guard type.isWorkDay else { return nil }
        let endDay = endsNextDay
            ? calendar.date(byAdding: .day, value: 1, to: normalizedDate) ?? normalizedDate
            : normalizedDate
        return Self.time(endTime, on: endDay, calendar: calendar)
    }

    var netWorkedSeconds: TimeInterval? {
        guard let start = normalizedStartTime, let end = normalizedEndTime else { return nil }
        return max(0, end.timeIntervalSince(start) - breakSeconds)
    }

    var isValid: Bool {
        validationIssue == nil
    }

    var validationIssue: WorkDayFormValidationIssue? {
        let maxFutureDate = calendar.date(byAdding: .year, value: 1, to: Date()) ?? Date.distantFuture
        guard normalizedDate <= maxFutureDate else { return .dateTooFarInFuture }

        let minPastDate = calendar.date(byAdding: .year, value: -10, to: Date()) ?? Date.distantPast
        guard normalizedDate >= minPastDate else { return .dateTooFarInPast }

        guard note.count <= 500 else { return .noteTooLong }

        if type.isWorkDay {
            guard bonusAmount >= 0 else { return .negativeBonus }
            guard let start = normalizedStartTime, let end = normalizedEndTime else { return .missingTimes }

            let duration = end.timeIntervalSince(start)
            guard duration > 0 && duration <= 24 * 3600 else { return .invalidDuration }
            guard breakSeconds >= 0 && breakSeconds <= duration else { return .breakTooLong }
            guard let netWorkedSeconds, netWorkedSeconds > 0 else { return .noNetHours }
        }

        return nil
    }

    func makeValidatedWorkDay() -> WorkDay? {
        guard isValid else { return nil }

        let candidate = WorkDay(date: normalizedDate, type: type)
        apply(to: candidate)

        guard candidate.isValid else { return nil }
        guard !candidate.type.isWorkDay || candidate.totalHours > 0 else { return nil }
        return candidate
    }

    func apply(to workDay: WorkDay) {
        workDay.date = normalizedDate
        workDay.type = type
        workDay.note = trimmedNote

        if type.isWorkDay {
            workDay.updateData(
                startTime: normalizedStartTime,
                endTime: normalizedEndTime,
                breakDuration: breakSeconds
            )
            workDay.bonusAmount = bonusAmount
        } else {
            workDay.updateData(startTime: nil, endTime: nil, breakDuration: 0)
            workDay.bonusAmount = 0
        }
    }

    /// Vrai si, ramenée au même jour, l'heure de fin n'est pas après celle de début.
    static func crossesMidnight(start: Date, end: Date, calendar: Calendar = .current) -> Bool {
        let referenceDay = calendar.startOfDay(for: start)
        guard let startOfRange = time(start, on: referenceDay, calendar: calendar),
              let endOfRange = time(end, on: referenceDay, calendar: calendar)
        else { return false }
        return endOfRange <= startOfRange
    }

    /// Heure du formulaire que l'on vient de toucher.
    enum EditedTime {
        case start, end
    }

    /// Heures du formulaire après un choix de l'utilisateur, sans interrupteur de nuit.
    /// - Fin choisie avant l'heure de début : elle tombe le lendemain (22 h – 6 h).
    ///   Une fin choisie après le début ramène la plage sur le même jour, et une fin
    ///   égale au début y reste aussi (0 h, formulaire invalide), comme sur la montre.
    /// - Début repoussé après la fin d'une plage du même jour : la fin suit, une heure
    ///   plus tard (et passe au lendemain si cette heure dépasse minuit).
    /// - Début d'une nuit déplacé : elle reste une nuit tant que la fin précède le début.
    /// Les comparaisons se font à la minute, comme les sélecteurs d'heure.
    /// Les heures renvoyées sont sur le jour du début.
    static func timesAfterEditing(
        _ edited: EditedTime,
        start: Date,
        end: Date,
        allowsOvernight: Bool,
        calendar: Calendar = .current
    ) -> (start: Date, end: Date, allowsOvernight: Bool) {
        let day = calendar.startOfDay(for: start)
        let sameDayEnd = time(end, on: day, calendar: calendar) ?? end
        // À la minute, comme les sélecteurs : des secondes héritées du chrono ne
        // doivent pas faire d'une fin « égale » au début une journée de 24 h.
        let startMinute = minuteOfDay(start, calendar: calendar)
        let endMinute = minuteOfDay(sameDayEnd, calendar: calendar)

        switch edited {
        case .end:
            // Comparaison stricte : une fin égale au début ne fait pas une journée de 24 h.
            return (start, sameDayEnd, endMinute < startMinute)
        case .start:
            if allowsOvernight {
                // Nuit : elle le reste tant que la fin précède le début. Un début placé
                // sur l'heure de fin (0 h) ou avant elle ramène la plage sur un seul jour.
                return (start, sameDayEnd, endMinute < startMinute)
            }
            guard startMinute > endMinute else {
                return (start, sameDayEnd, false)
            }
            let shiftedEnd = time(start.addingTimeInterval(3600), on: day, calendar: calendar) ?? sameDayEnd
            return (start, shiftedEnd, crossesMidnight(start: start, end: shiftedEnd, calendar: calendar))
        }
    }

    private static func minuteOfDay(_ date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// Nuit permise à l'ouverture du formulaire : la fin enregistrée tombe un autre jour
    /// que l'entrée ou, pour une nouvelle entrée, les dernières heures passaient minuit.
    static func endsOnLaterDay(
        _ workDay: WorkDay,
        lastStartTime: Date,
        lastEndTime: Date,
        calendar: Calendar = .current
    ) -> Bool {
        guard let end = workDay.endTime else {
            return crossesMidnight(start: lastStartTime, end: lastEndTime, calendar: calendar)
        }
        return !calendar.isDate(end, inSameDayAs: workDay.date)
    }

    /// La fin enregistrée tombe le lendemain : nuit permise et fin pas après le début.
    static func endsNextDay(
        start: Date,
        end: Date,
        allowsOvernight: Bool,
        calendar: Calendar = .current
    ) -> Bool {
        allowsOvernight && crossesMidnight(start: start, end: end, calendar: calendar)
    }

    /// Pause proposée pour une plage : elle doit laisser du temps travaillé,
    /// sinon le formulaire s'ouvrirait déjà invalide.
    static func fittingBreak(
        _ breakSeconds: TimeInterval,
        start: Date,
        end: Date,
        calendar: Calendar = .current
    ) -> TimeInterval {
        let referenceDay = calendar.startOfDay(for: start)
        guard let startOfRange = time(start, on: referenceDay, calendar: calendar),
              let sameDayEnd = time(end, on: referenceDay, calendar: calendar)
        else { return breakSeconds }

        let endOfRange = sameDayEnd > startOfRange
            ? sameDayEnd
            : calendar.date(byAdding: .day, value: 1, to: sameDayEnd) ?? sameDayEnd
        return breakSeconds < endOfRange.timeIntervalSince(startOfRange) ? breakSeconds : 0
    }

    static func time(_ time: Date, on date: Date, calendar: Calendar = .current) -> Date? {
        let components = calendar.dateComponents([.hour, .minute, .second], from: time)
        return calendar.date(
            bySettingHour: components.hour ?? 0,
            minute: components.minute ?? 0,
            second: components.second ?? 0,
            of: date
        )
    }

    /// Plage proposée après celles déjà saisies ce jour-là : début à la fin de la
    /// dernière, fin à l'heure habituelle si elle est plus tard, sinon une heure après.
    /// Nil si le jour n'a pas de plage, ou si la dernière finit un autre jour (nuit).
    static func followingRange(
        after ranges: [(start: Date, end: Date)],
        usualEnd: Date,
        on day: Date,
        calendar: Calendar = .current
    ) -> (start: Date, end: Date)? {
        guard let lastEnd = ranges.map({ $0.end }).max(),
              calendar.isDate(lastEnd, inSameDayAs: day)
        else { return nil }
        if let usual = time(usualEnd, on: day, calendar: calendar), usual > lastEnd {
            return (start: lastEnd, end: usual)
        }
        return (start: lastEnd, end: lastEnd.addingTimeInterval(3600))
    }
}

/// Pause choisie avec un sélecteur d'heure : l'heure est lue le 1er janvier 2001 en UTC,
/// un jour sans changement d'heure, pour que « 03:00 » vaille toujours 3 h.
enum BreakPickerTime {
    static let timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt

    /// Calendrier de l'utilisateur ramené en UTC.
    static var calendar: Calendar {
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        return calendar
    }

    /// Heure affichée pour une pause : minuit UTC du 1er janvier 2001 plus la durée.
    static func date(forSeconds seconds: TimeInterval) -> Date {
        Date(timeIntervalSinceReferenceDate: max(0, seconds))
    }

    /// Durée lue sur l'heure choisie, en heures et minutes.
    static func seconds(from date: Date) -> TimeInterval {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return TimeInterval((parts.hour ?? 0) * 3600 + (parts.minute ?? 0) * 60)
    }
}

/// Absence saisie sur une période : une entrée par jour normalement travaillé.
enum MultiDayAbsence {
    /// Longueur maximale d'une période, jour de début compris.
    static let maximumDays = 60

    /// Absences d'une journée entière : vacances, maladie, récupération.
    static func supports(_ type: WorkDayType) -> Bool {
        [.vacation, .sickLeave, .compensatory].contains(type)
    }

    /// Dernier jour possible : 60 jours au plus, et pas au-delà d'un an,
    /// comme la saisie d'une seule journée.
    static func latestEndDay(from first: Date, today: Date = Date(), calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: first)
        let byLength = calendar.date(byAdding: .day, value: maximumDays - 1, to: start) ?? start
        let byYear = calendar.date(byAdding: .year, value: 1, to: today).map { calendar.startOfDay(for: $0) } ?? byLength
        return max(start, min(byLength, byYear))
    }

    /// Jours de la période où créer une absence, dans l'ordre. Sont sautés les jours
    /// non travaillés selon l'horaire, les fériés et les jours qui ont déjà une entrée
    /// (`takenDays`, débuts de journée). Au plus `maximumDays` jours examinés.
    static func days(
        from first: Date,
        through last: Date,
        calendar: Calendar = .current,
        expectedHours: (Date) -> Double,
        isHoliday: (Date) -> Bool,
        takenDays: Set<Date>
    ) -> [Date] {
        var day = calendar.startOfDay(for: first)
        let end = calendar.startOfDay(for: last)
        var result: [Date] = []
        var examined = 0
        while day <= end && examined < maximumDays {
            if expectedHours(day) > 0, !isHoliday(day), !takenDays.contains(day) {
                result.append(day)
            }
            examined += 1
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        return result
    }
}

struct AddEditWorkDayView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let workDay: WorkDay

    // MARK: - State Properties (copie locale — le workDay n'est muté qu'au save)
    @State private var selectedType: WorkDayType = .work
    @State private var date: Date
    @State private var startTime: Date
    @State private var endTime: Date
    /// Une fin avant le début désigne le lendemain, sans option à afficher :
    /// vrai pour une session de nuit existante ou des dernières heures de nuit.
    @State private var allowsOvernight: Bool
    /// Pause en secondes (plus une heure du jour : voir `BreakPickerTime`).
    @State private var breakSeconds: TimeInterval
    @State private var bonusAmount: Double = 0.0
    @State private var note: String = ""
    @State private var isNewWorkDay: Bool
    @State private var showTypeAnimation = false
    /// Autres entrées du même jour : plage suivante proposée et recouvrement signalé.
    /// Le formulaire affiche la plage « suivante » proposée (début à la fin de la dernière, sans pause).
    @State private var usesFollowingRange = false
    @State private var sameDayEntries: [WorkDay] = []
    @State private var showDeleteConfirmation = false
    /// Absence sur plusieurs jours (nouvelle entrée seulement).
    @State private var spansSeveralDays = false
    @State private var lastDay: Date
    /// Jours qui recevront une absence, d'après la période choisie.
    @State private var multiDayDays: [Date] = []

    // MARK: - Focus State
    @FocusState private var focusedField: Field?

    enum Field: Hashable {
        case bonus, note
    }

    private let settings = UserSettings.shared

    // MARK: - Initialization
    init(workDay: WorkDay) {
        self.workDay = workDay
        _selectedType = State(initialValue: workDay.type)
        _date = State(initialValue: workDay.date)
        
        // Une entrée pas encore insérée est nouvelle, quel que soit son type
        // (Congés ouvre le formulaire avec le type vacances).
        _isNewWorkDay = State(initialValue: workDay.modelContext == nil)
        _lastDay = State(initialValue: Calendar.current.startOfDay(for: workDay.date))
        
        // Utiliser les heures sauvegardées ou les heures existantes du workDay
        let startTime = workDay.startTime ?? UserSettings.shared.lastStartTime
        let endTime = workDay.endTime ?? UserSettings.shared.lastEndTime
        _startTime = State(initialValue: WorkDayFormDraft.time(startTime, on: workDay.date) ?? startTime)
        _endTime = State(initialValue: WorkDayFormDraft.time(endTime, on: workDay.date) ?? endTime)
        _allowsOvernight = State(initialValue: Self.endsOnLaterDay(workDay))

        // Initialiser la pause : utiliser la valeur existante ou la dernière pause sauvegardée
        _breakSeconds = State(initialValue: (workDay.startTime != nil) ? workDay.breakDuration : Self.newEntryBreakSeconds())
        
        _bonusAmount = State(initialValue: workDay.bonusAmount)
        _note = State(initialValue: workDay.note ?? "")
    }
    
    // MARK: - Body
    var body: some View {
        Form {
            // Section Détails de la Journée
            Section {
                DatePicker("workDay.date".localized, selection: $date, displayedComponents: .date)

                if canSpanSeveralDays {
                    Toggle("workDay.multiDay".localized, isOn: $spansSeveralDays.animation())
                        .accessibilityIdentifier("workDay.multiDay")
                    if spansSeveralDays {
                        DatePicker(
                            "workDay.multiDay.until".localized,
                            selection: $lastDay,
                            in: lastDayRange,
                            displayedComponents: .date
                        )
                        .accessibilityIdentifier("workDay.multiDay.until")
                    }
                }
                
                // Picker avec animation de type
                Picker("workDay.type".localized, selection: $selectedType) {
                    ForEach(WorkDayType.allCases.filter { $0 != .training }, id: \.self) { type in
                        Label(type.localizedName, systemImage: type.icon)
                            .tag(type)
                    }
                }
                .onChange(of: selectedType) { oldValue, newValue in
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                        showTypeAnimation = true
                    }
                    // Reset time fields when switching away from work type
                    if oldValue == .work && newValue != .work {
                        bonusAmount = 0
                    } else if oldValue != .work && newValue == .work {
                        // Restore last used times when switching back to work
                        applyUsualTimes()
                        if isNewWorkDay {
                            applyFollowingRange()
                        }
                    }
                    refreshMultiDayDays()
                    Task {
                        try? await Task.sleep(for: .milliseconds(300))
                        showTypeAnimation = false
                    }
                }
                
                if selectedType == .work {
                    // Heures de travail avec animations
                    Group {
                        // Seuls les choix de l'utilisateur passent par ces liaisons :
                        // les heures posées par le code ne déclenchent rien.
                        DatePicker("workDay.startTime".localized, selection: timePickerSelection(.start), displayedComponents: .hourAndMinute)

                        DatePicker("workDay.endTime".localized, selection: timePickerSelection(.end), displayedComponents: .hourAndMinute)

                        // Avertissement seulement : l'enregistrement reste possible.
                        if overlapsAnotherRange {
                            Label("workDay.overlapWarning".localized, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                                .accessibilityIdentifier("workDay.overlapWarning")
                        }

                        DatePicker("workDay.breakDuration".localized, selection: breakPickerSelection, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.compact)
                            // Heure lue en UTC : aucun changement d'heure ne fausse la durée.
                            .environment(\.timeZone, BreakPickerTime.timeZone)
                            .environment(\.calendar, BreakPickerTime.calendar)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            } header: {
                Label("workDay.details".localized, systemImage: "info.circle")
            } footer: {
                if isMultiDay {
                    Text("workDay.multiDay.count".localized(multiDayDays.count))
                }
            }
            
            // Section Bonus - avec animation
            if selectedType == .work {
                Section {
                    HStack {
                        TextField("workDay.bonus".localized, value: $bonusAmount, format: .currency(code: Locale.current.currency?.identifier ?? "EUR"))
                        .keyboardType(.decimalPad)
                            .focused($focusedField, equals: .bonus)
                            .submitLabel(.next)
                            .onSubmit {
                                focusedField = .note
                            }
                        
                        // Boutons rapides pour bonus
                        if bonusAmount == 0 {
                            HStack(spacing: 8) {
                                ForEach([10.0, 25.0, 50.0], id: \.self) { amount in
                                    Button("+\(Int(amount))") {
                                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                                            bonusAmount = amount
                                        }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, DS.Spacing.sm)
                                    .padding(.vertical, DS.Spacing.xs)
                                    .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: DS.Radius.small))
                                }
                            }
                        }
                    }
                } header: {
                    Label("workDay.bonus".localized, systemImage: "dollarsign.circle")
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            
            // Section Note
            Section {
                TextField("workDay.note".localized, text: $note, axis: .vertical)
                    .lineLimit(3...6)
                    .focused($focusedField, equals: .note)
                    .submitLabel(.done)
                    .onSubmit {
                        focusedField = nil
                    }
            } header: {
                Label("workDay.note".localized, systemImage: "note.text")
            }

            if let validationIssue = currentDraft.validationIssue {
                Section {
                    Label(validationIssue.localizedMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("workDay.validationMessage")
                } header: {
                    Label("workDay.validation.title".localized, systemImage: "checklist")
                }
            }
            
            // Section résumé (pour journée de travail)
            if selectedType == .work && (endsNextDay || startTime < endTime) {
                Section {
                    HStack {
                        Label("workDay.totalDuration".localized, systemImage: "clock")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(calculatedDuration)
                            .fontWeight(.medium)
                            .foregroundStyle(.blue)
                    }
                    if settings.hourlyRate(for: date) > 0 {
                        HStack {
                            Label("stats.earnings".localized, systemImage: "banknote")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(settings.formatCurrency(calculatedEarnings))
                                .fontWeight(.semibold)
                                .foregroundStyle(.green)
                        }
                    }
                } header: {
                    Label("workDay.summary".localized, systemImage: "chart.bar")
                }
            }

            // Suppression, en modification seulement.
            if !isNewWorkDay {
                Section {
                    Button(role: .destructive) {
                        focusedField = nil
                        showDeleteConfirmation = true
                    } label: {
                        Label("workDay.delete".localized, systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("workDay.delete")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemGroupedBackground))
        .navigationTitle(isNewWorkDay ? "workDay.new".localized : "workDay.edit".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("action.cancel".localized) {
                    focusedField = nil
                    dismiss()
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("action.save".localized) {
                    focusedField = nil
                    saveWorkDay()
                }
                .fontWeight(.semibold)
                .disabled(!isFormValid())
            }
            
            // Toolbar pour le clavier
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("action.done".localized) {
                    focusedField = nil
                }
            }
        }
        .confirmationDialog(
            "workDay.delete.title".localized,
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("action.delete".localized, role: .destructive) {
                deleteWorkDay()
            }
            Button("action.cancel".localized, role: .cancel) {}
        } message: {
            Text("calendar.delete.message".localized)
        }
        .onAppear {
            loadWorkDay()
            loadSameDayEntries()
            if isNewWorkDay && selectedType == .work {
                applyFollowingRange()
            }
            refreshMultiDayDays()
        }
        .onChange(of: date) { _, newDate in
            alignDisplayedTimes(with: newDate)
            loadSameDayEntries()
            if isNewWorkDay && selectedType == .work {
                let wasFollowingRange = usesFollowingRange
                // Jour sans plage après un jour qui en avait : la plage « suivante » et sa
                // pause nulle ne valent plus, on reprend les heures et la pause habituelles.
                if !applyFollowingRange() && wasFollowingRange {
                    applyUsualTimes()
                }
            }
            refreshMultiDayDays()
        }
        .onChange(of: lastDay) { _, _ in
            refreshMultiDayDays()
        }
        .onChange(of: spansSeveralDays) { _, _ in
            refreshMultiDayDays()
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: selectedType)
        .withErrorHandling()
    }
    
    // MARK: - Computed Properties
    private var calculatedDuration: String {
        let netDuration = currentDraft.netWorkedSeconds ?? 0
        // Heures-minutes arrondies à la minute (formateur partagé).
        return WorkTimeCalculations.formattedTimeInterval(TimeInterval(netDuration))
    }

    /// Rémunération estimée du brouillon courant : heures nettes × taux horaire + bonus.
    private var calculatedEarnings: Double {
        let hours = (currentDraft.netWorkedSeconds ?? 0) / 3600.0
        return hours * settings.hourlyRate(for: date) + bonusAmount
    }

    private var currentDraft: WorkDayFormDraft {
        WorkDayFormDraft(
            date: date,
            type: selectedType,
            startTime: startTime,
            endTime: endTime,
            breakSeconds: breakSeconds,
            bonusAmount: bonusAmount,
            note: note,
            endsNextDay: endsNextDay
        )
    }

    /// Le sélecteur montre la pause comme une heure, la valeur reste en secondes.
    private var breakPickerSelection: Binding<Date> {
        Binding(
            get: { BreakPickerTime.date(forSeconds: breakSeconds) },
            set: { breakSeconds = BreakPickerTime.seconds(from: $0) }
        )
    }

    /// Début ou fin choisis à la main. Une fin avant le début désigne le lendemain
    /// (journée de nuit) au lieu de reculer le début.
    private func timePickerSelection(_ edited: WorkDayFormDraft.EditedTime) -> Binding<Date> {
        Binding(
            get: { edited == .start ? startTime : endTime },
            set: { newValue in
                let times = WorkDayFormDraft.timesAfterEditing(
                    edited,
                    start: edited == .start ? newValue : startTime,
                    end: edited == .end ? newValue : endTime,
                    allowsOvernight: allowsOvernight
                )
                let endMoved = edited == .start && times.end != endTime
                startTime = times.start
                allowsOvernight = times.allowsOvernight
                if endMoved {
                    withAnimation {
                        endTime = times.end
                    }
                } else {
                    endTime = times.end
                }
            }
        )
    }

    private var endsNextDay: Bool {
        WorkDayFormDraft.endsNextDay(start: startTime, end: endTime, allowsOvernight: allowsOvernight)
    }

    private var canSpanSeveralDays: Bool {
        isNewWorkDay && MultiDayAbsence.supports(selectedType)
    }

    private var isMultiDay: Bool {
        canSpanSeveralDays && spansSeveralDays
    }

    private var lastDayRange: ClosedRange<Date> {
        let first = Calendar.current.startOfDay(for: date)
        return first...MultiDayAbsence.latestEndDay(from: first)
    }

    /// Vrai si les heures saisies recouvrent une autre plage du même jour.
    private var overlapsAnotherRange: Bool {
        guard selectedType == .work,
              let start = currentDraft.normalizedStartTime,
              let end = currentDraft.normalizedEndTime,
              start < end
        else { return false }
        return EntryCheck.completeRanges(in: sameDayEntries).contains { other in
            EntryCheck.overlaps((start: start, end: end), (start: other.startTime!, end: other.endTime!))
        }
    }

    private static func newEntryBreakSeconds() -> TimeInterval {
        let settings = UserSettings.shared
        return WorkDayFormDraft.fittingBreak(
            settings.lastBreakDuration,
            start: settings.lastStartTime,
            end: settings.lastEndTime
        )
    }

    private static func endsOnLaterDay(_ workDay: WorkDay) -> Bool {
        // Nouvelle entrée : les dernières heures peuvent venir d'une session de nuit.
        let settings = UserSettings.shared
        return WorkDayFormDraft.endsOnLaterDay(
            workDay,
            lastStartTime: settings.lastStartTime,
            lastEndTime: settings.lastEndTime
        )
    }
    
    // MARK: - Private Methods
    private func loadWorkDay() {
        let workDayID = workDay.id
        let predicate: Predicate<WorkDay> = #Predicate { $0.id == workDayID }
        let descriptor = FetchDescriptor<WorkDay>(predicate: predicate)

        do {
            let fetchedWorkDays = try modelContext.fetch(descriptor)
            // Absente de la base = nouvelle, même pré-remplie : elle doit être insérée.
            isNewWorkDay = fetchedWorkDays.isEmpty
        } catch {
            AppLogger.error("Failed to fetch WorkDay", category: AppLogger.general, error: error)
            isNewWorkDay = true
        }
        
        selectedType = workDay.type
        date = workDay.date
        
        if workDay.type == .work {
            let loadedStart = workDay.startTime ?? UserSettings.shared.lastStartTime
            let loadedEnd = workDay.endTime ?? UserSettings.shared.lastEndTime
            startTime = WorkDayFormDraft.time(loadedStart, on: date) ?? loadedStart
            endTime = WorkDayFormDraft.time(loadedEnd, on: date) ?? loadedEnd
            allowsOvernight = Self.endsOnLaterDay(workDay)

            // Utiliser la pause existante si l'entrée a des données, sinon la dernière pause sauvegardée
            breakSeconds = (workDay.startTime != nil) ? workDay.breakDuration : Self.newEntryBreakSeconds()

            bonusAmount = workDay.bonusAmount
        } else {
            // Pour les types non-travail, utiliser des valeurs par défaut
            let calendar = Calendar.current
            startTime = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: date) ?? Date()
            endTime = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: date) ?? Date()
            breakSeconds = 3600
            bonusAmount = 0
        }
        
        note = workDay.note ?? ""
    }
    
    private func saveWorkDay() {
        let draft = currentDraft
        let previousDate = workDay.date

        guard draft.makeValidatedWorkDay() != nil else {
            ErrorManager.shared.handleValidationError("error.invalidData".localized)
            return
        }

        if isMultiDay {
            saveMultiDayAbsence(draft)
            return
        }

        // Appliquer toutes les valeurs locales au workDay uniquement après validation.
        draft.apply(to: workDay)

        do {
            if isNewWorkDay {
                modelContext.insert(workDay)
            }

            // Rapprochement, sauvegarde, stats, Siri, widget et montre.
            try WorkDayRepository(modelContext: modelContext)
                .save(touching: [previousDate, workDay.date])

            if selectedType.isWorkDay {
                settings.updateLastUsedTimes(
                    start: draft.normalizedStartTime,
                    end: draft.normalizedEndTime,
                    breakDuration: draft.breakSeconds
                )
            }

            Haptic.notification(.success)
        } catch {
            modelContext.rollback()
            ErrorManager.shared.handle(error, context: "SaveWorkDay")
            return
        }

        dismiss()
    }
    
    /// Une entrée par jour retenu, enregistrées en une seule fois.
    private func saveMultiDayAbsence(_ draft: WorkDayFormDraft) {
        let days = multiDayDaysForSelection()
        guard !days.isEmpty else {
            ErrorManager.shared.handleValidationError("error.invalidData".localized)
            return
        }

        do {
            for day in days {
                let dayDraft = WorkDayFormDraft(
                    date: day,
                    type: draft.type,
                    startTime: draft.startTime,
                    endTime: draft.endTime,
                    breakSeconds: draft.breakSeconds,
                    bonusAmount: 0,
                    note: draft.note
                )
                guard let entry = dayDraft.makeValidatedWorkDay() else { continue }
                modelContext.insert(entry)
            }

            // Rapprochement, sauvegarde, stats, Siri, widget et montre.
            try WorkDayRepository(modelContext: modelContext).save(touching: days)
            Haptic.notification(.success)
        } catch {
            ErrorManager.shared.handle(error, context: "SaveMultiDayAbsence")
            return
        }

        dismiss()
    }

    private func deleteWorkDay() {
        do {
            // Suppression, rapprochement du jour, stats, Siri, widget et montre.
            try WorkDayRepository(modelContext: modelContext).delete(workDay)
            Haptic.notification(.success)
        } catch {
            ErrorManager.shared.handle(error, context: "DeleteWorkDay")
            return
        }
        dismiss()
    }

    private func loadSameDayEntries() {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { return }
        let currentID = workDay.id
        let descriptor = FetchDescriptor<WorkDay>(predicate: #Predicate {
            $0.date >= day && $0.date < nextDay && !$0.isDeleted && $0.id != currentID
        })
        do {
            sameDayEntries = try modelContext.fetch(descriptor)
        } catch {
            AppLogger.error("Failed to fetch same-day entries", category: AppLogger.general, error: error)
            sameDayEntries = []
        }
    }

    /// Nouvelle plage d'un jour qui en a déjà : elle suit la dernière, sans pause.
    /// Renvoie `false` si le jour n'a pas de plage à suivre (formulaire inchangé).
    @discardableResult
    private func applyFollowingRange() -> Bool {
        let ranges = EntryCheck.completeRanges(in: sameDayEntries).map {
            (start: $0.startTime!, end: $0.endTime!)
        }
        guard let range = WorkDayFormDraft.followingRange(
            after: ranges,
            usualEnd: settings.lastEndTime,
            on: date
        ) else { return false }

        startTime = range.start
        endTime = WorkDayFormDraft.time(range.end, on: date) ?? range.end
        allowsOvernight = WorkDayFormDraft.crossesMidnight(start: range.start, end: range.end)
        breakSeconds = 0
        usesFollowingRange = true
        return true
    }

    /// Heures et pause habituelles, alignées sur la date choisie (jour sans plage).
    private func applyUsualTimes() {
        startTime = WorkDayFormDraft.time(settings.lastStartTime, on: date) ?? settings.lastStartTime
        endTime = WorkDayFormDraft.time(settings.lastEndTime, on: date) ?? settings.lastEndTime
        allowsOvernight = WorkDayFormDraft.crossesMidnight(start: settings.lastStartTime, end: settings.lastEndTime)
        breakSeconds = Self.newEntryBreakSeconds()
        usesFollowingRange = false
    }

    /// Garde « Jusqu'au » dans la période permise et recalcule les jours retenus.
    private func refreshMultiDayDays() {
        let range = lastDayRange
        if lastDay < range.lowerBound {
            lastDay = range.lowerBound
        } else if lastDay > range.upperBound {
            lastDay = range.upperBound
        }
        multiDayDays = isMultiDay ? multiDayDaysForSelection() : []
    }

    /// Jours de la période sans entrée, normalement travaillés et non fériés
    /// (fériés du canton choisi si la fonction est active).
    private func multiDayDaysForSelection() -> [Date] {
        guard isMultiDay else { return [] }
        let calendar = Calendar.current
        let first = calendar.startOfDay(for: date)
        let last = min(calendar.startOfDay(for: lastDay), MultiDayAbsence.latestEndDay(from: first))
        guard let end = calendar.date(byAdding: .day, value: 1, to: last) else { return [] }

        do {
            let descriptor = FetchDescriptor<WorkDay>(predicate: #Predicate {
                $0.date >= first && $0.date < end && !$0.isDeleted
            })
            let taken = Set(try modelContext.fetch(descriptor).map { calendar.startOfDay(for: $0.date) })
            // Un 1er mai férié l'après-midi seulement reste un jour travaillé.
            let schedule = settings.activeHolidays
            let years = Set([first, last].map { calendar.component(.year, from: $0) })
            let holidays = Set(years.flatMap { schedule?.holidays(in: $0) ?? [] }
                .filter { !$0.isAfternoonOnly }
                .map { calendar.startOfDay(for: $0.date) })

            return MultiDayAbsence.days(
                from: first,
                through: last,
                calendar: calendar,
                expectedHours: { settings.expectedDailyHours(for: $0, calendar: calendar) },
                isHoliday: { holidays.contains($0) },
                takenDays: taken
            )
        } catch {
            AppLogger.error("Failed to fetch entries for absence period", category: AppLogger.general, error: error)
            return []
        }
    }

    private func isFormValid() -> Bool {
        currentDraft.isValid && (!isMultiDay || !multiDayDays.isEmpty)
    }

    private func alignDisplayedTimes(with selectedDate: Date) {
        startTime = WorkDayFormDraft.time(startTime, on: selectedDate) ?? startTime
        endTime = WorkDayFormDraft.time(endTime, on: selectedDate) ?? endTime
    }
}

#Preview {
    NavigationStack {
        AddEditWorkDayView(workDay: WorkDay())
            .modelContainer(for: WorkDay.self, inMemory: true)
    }
}
