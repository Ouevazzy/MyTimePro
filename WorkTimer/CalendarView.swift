import SwiftUI
import SwiftData
import TipKit

/// Identifiant stable pour relancer le chargement SwiftData (période, mode, ou invalidation explicite).
private struct CalendarLoadIdentity: Hashable {
    let displayDate: Date
    let mode: CalendarViewMode
    let dataRevision: Int
}

struct CalendarView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding private var focusedDate: Date?

    // État principal
    @State private var selectedDate: Date
    @State private var displayDate: Date
    @State private var calendarViewMode: CalendarViewMode = .month
    @State private var calendarDataRevision = 0
    @State private var preferredDayOfMonth: Int

    // Gestion des feuilles modales
    @State private var showingAddWorkDay = false
    // ✅ .sheet(item:) : le WorkDay à éditer est capturé au moment du tap.
    @State private var editingWorkDay: WorkDay?
    @State private var workDayPendingDeletion: WorkDay?
    @State private var showingDatePicker = false
    
    // Animation du mois
    @State private var slideDirection: SlideDirection = .none
    // Le décalage du glissement de la vue Jour vit dans CalendarDayPager (@GestureState) :
    // le geste ne réévalue plus toute la CalendarView à chaque image.

    // Nouvelles optimisations
    @State private var workDaysByDate: [Date: [WorkDay]] = [:]  // Lookup O(1), plusieurs entrées par date
    // ✅ Version des données : les MonthSectionView (Equatable) ne se re-rendent
    // que quand cette valeur change, pas à chaque réévaluation du body.
    @State private var workDaysVersion = 0
    @State private var isFiltering = false
    // ✅ Période déjà chargée : évite un re-fetch SwiftData à chaque mois scrollé
    @State private var loadedInterval: DateInterval?
    @State private var loadedRevision = -1

    // Scroll vertical continu entre les mois (façon Calendrier Apple)
    @State private var scrolledMonth: Date?
    @AppStorage("calendar.showWeekNumbers") private var showWeekNumbers = false
    @AppStorage("calendar.eventDisplayMode") private var eventDisplayMode: CalendarEventDisplayMode = .compact
    
    // Valeurs calculées
    private let calendar = CalendarGridLayout.displayCalendar
    
    // Constantes d'animation
    private enum SlideDirection {
        case none, left, right
    }

    private let addWorkDayTip = CalendarAddWorkDayTip()

    init(focusedDate: Binding<Date?> = .constant(nil)) {
        let calendar = CalendarGridLayout.displayCalendar
        let initialDate = calendar.startOfDay(for: focusedDate.wrappedValue ?? Date())

        _focusedDate = focusedDate
        _selectedDate = State(initialValue: initialDate)
        _displayDate = State(initialValue: CalendarGridLayout.monthDisplayDate(for: initialDate, calendar: calendar))
        _preferredDayOfMonth = State(initialValue: calendar.component(.day, from: initialDate))
        _scrolledMonth = State(initialValue: CalendarGridLayout.monthDisplayDate(for: initialDate, calendar: calendar))
    }
    
    // Jours de la semaine alignés sur la même grille que les dates.
    private var weekDaySymbols: [String] {
        CalendarGridLayout.weekdaySymbols(for: calendar)
    }
    
    // MARK: - Computed Properties
    private var visibleWeekDates: [Date] {
        CalendarGridLayout.weekDates(for: displayDate, calendar: calendar)
    }
    
    // MARK: - Body
    var body: some View {
        VStack(spacing: 0) {
            calendarModePicker

            if calendarViewMode == .month {
                weekdayHeader
            }

            ZStack {
                Group {
                    switch calendarViewMode {
                    case .year:
                        CalendarYearView(
                            selectedDate: selectedDate,
                            displayDate: displayDate,
                            calendar: calendar,
                            onSelectMonth: openMonth(_:)
                        )
                        .transition(.scale(scale: 0.94).combined(with: .opacity))
                    case .month:
                        monthCalendarView
                            .transition(.scale(scale: 1.04).combined(with: .opacity))
                    case .week:
                        CalendarDayPager(onSwipe: swipeDay(by:)) {
                            dayCalendarView
                        }
                        .transition(slideTransition(for: slideDirection))
                    }
                }
                .animation(.spring(response: 0.34, dampingFraction: 0.88), value: calendarViewMode)

                if isFiltering && workDaysByDate.isEmpty && calendarViewMode != .year {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.ultraThinMaterial.opacity(0.5))
                        .transition(.opacity)
                }
            }
            .simultaneousGesture(
                MagnifyGesture()
                    .onEnded { value in
                        withAnimation(DS.Animation.navigation) {
                            switch (calendarViewMode, value.magnification) {
                            case (.year, 1.15...):
                                openMonth(displayDate)
                            case (.month, ..<0.85):
                                openYearOverview()
                            case (.month, 1.15...):
                                openDay(selectedDate)
                            case (.week, ..<0.85):
                                openMonth(selectedDate)
                            default:
                                break
                            }
                        }
                    }
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .dsScreenBackground(.purple)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if calendarViewMode == .month {
                selectionPreview
                    .padding(.horizontal)
                    .padding(.vertical, DS.Spacing.sm)
                    .background(Color(.systemGroupedBackground))
            }
        }
            // Barre de navigation visible, comme les autres onglets : retour à l'année
            // ou au mois à gauche, options puis le « + » commun à droite.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if calendarViewMode != .year {
                    ToolbarItem(placement: .topBarLeading) {
                        leadingCalendarControl
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    calendarViewMenu
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .primaryAction) {
                    calendarAddButton
                }
            }
            .sensoryFeedback(.selection, trigger: calendarViewMode)
            .sensoryFeedback(.selection, trigger: selectedDate)
            // Léger retour haptique quand un nouveau mois devient visible (façon Calendrier Apple)
            .sensoryFeedback(.impact(weight: .light), trigger: displayDate)
            .onAppear {
                applyFocusedDateIfNeeded()
            }
            .sheet(isPresented: $showingAddWorkDay, onDismiss: {
                calendarDataRevision += 1
            }) {
                NavigationStack {
                    AddEditWorkDayView(workDay: WorkDay(date: calendar.startOfDay(for: selectedDate)))
                }
            }
            .sheet(item: $editingWorkDay, onDismiss: {
                calendarDataRevision += 1
            }) { workDay in
                NavigationStack {
                    AddEditWorkDayView(workDay: workDay)
                }
            }
            .sheet(isPresented: $showingDatePicker) {
                DatePickerSheet(
                    initialDate: selectedDate
                ) { date in
                    let normalizedDate = calendar.startOfDay(for: date)
                    withAnimation(DS.Animation.navigation) {
                        selectDate(normalizedDate)
                        displayDate = displayDate(for: normalizedDate, mode: calendarViewMode)
                        slideDirection = .none
                    }
                }
            }
            .confirmationDialog(
                "calendar.delete.title".localized,
                isPresented: Binding(
                    get: { workDayPendingDeletion != nil },
                    set: { if !$0 { workDayPendingDeletion = nil } }
                ),
                presenting: workDayPendingDeletion
            ) { workDay in
                Button("action.delete".localized, role: .destructive) {
                    withAnimation(DS.Animation.interactive) {
                        deleteWorkDay(workDay)
                    }
                    workDayPendingDeletion = nil
                }
                Button("action.cancel".localized, role: .cancel) {
                    workDayPendingDeletion = nil
                }
            } message: { _ in
                Text("calendar.delete.message".localized)
            }
            .onChange(of: selectedDate) { oldValue, newValue in
                let normalizedDate = calendar.startOfDay(for: newValue)

                if normalizedDate != newValue {
                    selectedDate = normalizedDate
                    return
                }

                let shouldUpdateDisplayDate: Bool
                if calendarViewMode == .year {
                    shouldUpdateDisplayDate = false
                } else if calendarViewMode == .month {
                    shouldUpdateDisplayDate = !calendar.isDate(oldValue, equalTo: newValue, toGranularity: .month)
                } else {
                    shouldUpdateDisplayDate = !calendar.isDate(oldValue, inSameDayAs: normalizedDate)
                }

                if shouldUpdateDisplayDate {
                    withAnimation(DS.Animation.navigation) {
                        displayDate = displayDate(for: normalizedDate, mode: calendarViewMode)
                        slideDirection = .none
                    }
                }
            }
            // Saisie, suppression, jours fériés ou import iCloud : relecture (lecture seule).
            .onReceive(NotificationCenter.default.publisher(for: .workDaysDidChange)) { _ in
                calendarDataRevision += 1
            }
            .onChange(of: focusedDate) { _, _ in
                applyFocusedDateIfNeeded()
            }
            .task(id: CalendarLoadIdentity(
                displayDate: displayDate,
                mode: calendarViewMode,
                dataRevision: calendarDataRevision
            )) {
                await updateDisplayedWorkDays()
            }
            .withErrorHandling()
    }

    // MARK: - Composants d'interface

    private var selectedHoliday: SwissHolidayDay? {
        UserSettings.shared.activeHolidayRegion.flatMap {
            SwissHolidayCalendar.holiday(on: selectedDate, region: $0)
        }
    }

    private var selectionPreview: some View {
        let entries = findWorkDays(for: selectedDate)
        let holiday = selectedHoliday
        let importer = SwissHolidayImporter(context: modelContext)
        let addable = holiday.flatMap { entries.isEmpty && importer.canAdd($0) ? $0 : nil }
        return CalendarDaySummary(
            date: selectedDate,
            entries: entries,
            holiday: holiday,
            onAddHoliday: addable.map { day in
                {
                    do {
                        try importer.add([day])
                        Haptic.notification(.success)
                    } catch {
                        ErrorManager.shared.handle(error, context: "SwissHolidayAdd")
                    }
                }
            }
        )
    }

    private var calendarAddButton: some View {
        AddWorkDayButton(accessibilityIdentifier: "calendar.add", action: beginAddingWorkDay)
            .popoverTip(addWorkDayTip, arrowEdge: .top)
    }

    private var calendarModePicker: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                    viewModePicker
                    todayButton
                }
            } else {
                HStack(spacing: DS.Spacing.sm) {
                    viewModePicker
                    todayButton
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, DS.Spacing.xs)
    }

    private var viewModePicker: some View {
        Picker("calendar.mode.label".localized, selection: Binding(
            get: { calendarViewMode },
            set: { mode in
                switch mode {
                case .year: openYearOverview()
                case .month: openMonth(selectedDate)
                case .week: openDay(selectedDate)
                }
            }
        )) {
            Text("calendar.mode.year".localized).tag(CalendarViewMode.year)
            Text("calendar.mode.month".localized).tag(CalendarViewMode.month)
            Text("calendar.mode.day".localized).tag(CalendarViewMode.week)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("calendar.view-selector")
    }

    @ViewBuilder
    private var leadingCalendarControl: some View {
        switch calendarViewMode {
        case .year:
            EmptyView()
        case .month:
            Button(action: openYearOverview) {
                backLabel(displayDate.formatted(.dateTime.year()))
            }
            .accessibilityLabel("calendar.yearOverview".localized)
            .accessibilityIdentifier("calendar.year-overview")
        case .week:
            Button {
                openMonth(selectedDate)
            } label: {
                backLabel(selectedDate.formatted(.dateTime.month(.wide)).capitalized)
            }
            .accessibilityLabel("calendar.backToMonth".localized)
            .accessibilityIdentifier("calendar.back-to-month")
        }
    }

    /// Chevron et texte visibles : un Label n'afficherait que l'icône dans la barre.
    private func backLabel(_ title: String) -> some View {
        HStack(spacing: DS.Spacing.xs) {
            Image(systemName: "chevron.left")
                .fontWeight(.semibold)
            Text(title)
        }
    }

    private var calendarViewMenu: some View {
        Menu {
            Button {
                showingDatePicker = true
            } label: {
                Label("calendar.selectDate".localized, systemImage: "calendar")
            }

            Toggle(isOn: $showWeekNumbers) {
                Label("calendar.weekNumbers".localized, systemImage: "number")
            }

            Picker("calendar.view.label".localized, selection: $eventDisplayMode) {
                ForEach(CalendarEventDisplayMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .accessibilityLabel("calendar.options".localized)
        .accessibilityIdentifier("calendar.mode")
    }

    private var todayButton: some View {
        Button(action: goToToday) {
            Text("calendar.today".localized)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, DS.Spacing.xs)
                .frame(minHeight: 44)
                .fixedSize()
        }
        .buttonStyle(.glass)
        .accessibilityLabel("accessibility.today".localized)
        .accessibilityIdentifier("calendar.today")
    }

    // Abréviations localisées : mardi et mercredi restent distincts.
    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            if showWeekNumbers && calendarViewMode == .month {
                Color.clear.frame(width: 22, height: 1)
            }

            ForEach(Array(weekDaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(DS.Colors.secondaryText)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    /// Vue Mois (CalendarMonthView) branchée sur l'état et les actions du calendrier.
    private var monthCalendarView: some View {
        CalendarMonthView(
            selectedDate: selectedDate,
            displayDate: $displayDate,
            scrolledMonth: $scrolledMonth,
            calendarViewMode: calendarViewMode,
            preferredDayOfMonth: preferredDayOfMonth,
            showWeekNumbers: showWeekNumbers,
            eventDisplayMode: eventDisplayMode,
            workDaysVersion: workDaysVersion,
            calendar: calendar,
            findWorkDays: findWorkDays(for:),
            onSelectDate: { date, updatePreferredDay in
                selectDate(date, updatePreferredDay: updatePreferredDay)
            },
            onEdit: { workDay in
                selectDate(workDay.date)
                editingWorkDay = workDay
            },
            onDelete: { workDay in
                workDayPendingDeletion = workDay
            },
            onAdd: { date in
                selectDate(date)
                showingAddWorkDay = true
            }
        )
    }

    /// Vue Jour (CalendarDayModeView) : bandeau hebdomadaire, puis véritable ligne horaire.
    private var dayCalendarView: some View {
        CalendarDayModeView(
            selectedDate: selectedDate,
            weekDates: visibleWeekDates,
            holiday: selectedHoliday,
            calendar: calendar,
            findWorkDays: findWorkDays(for:),
            onSelectDay: { date in
                selectDate(date)
                displayDate = date
            },
            onAdd: beginAddingWorkDay,
            onEdit: { workDay in editingWorkDay = workDay },
            onDelete: { workDay in workDayPendingDeletion = workDay }
        )
    }

    /// Fin du glissement de la vue Jour (CalendarDayPager) : -1 jour précédent, 1 jour suivant.
    private func swipeDay(by offset: Int) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
            slideDirection = offset < 0 ? .right : .left
            shiftDay(by: offset)
        }
    }

    // MARK: - Transitions

    private func slideTransition(for direction: SlideDirection) -> AnyTransition {
        .asymmetric(
            insertion: .move(edge: direction == .right ? .leading : .trailing)
                .combined(with: .opacity),
            removal: .move(edge: direction == .right ? .trailing : .leading)
                .combined(with: .opacity)
        )
    }

    // MARK: - Méthodes d'optimisation

    // Lecture déléguée à CalendarDataLoader ; le cache et la révision restent ici.
    @MainActor
    private func updateDisplayedWorkDays() async {
        let currentMode = calendarViewMode
        let currentDisplayDate = calendar.startOfDay(for: displayDate)
        let currentDataRevision = calendarDataRevision
        let currentWeekDates = CalendarGridLayout.weekDates(for: currentDisplayDate, calendar: calendar)

        guard currentMode != .year else {
            isFiltering = false
            return
        }

        // ✅ Skip : la période visible (+1 mois de marge) est déjà couverte par le
        // dernier fetch (±2 mois) → pas de re-fetch à chaque mois scrollé.
        if currentDataRevision == loadedRevision,
           let loaded = loadedInterval,
           let needed = CalendarDataLoader.neededInterval(
               mode: currentMode,
               displayDate: currentDisplayDate,
               weekDates: currentWeekDates,
               calendar: calendar
           ),
           loaded.start <= needed.start, loaded.end >= needed.end {
            return
        }

        isFiltering = true
        defer { isFiltering = false }

        let result = CalendarDataLoader.load(
            mode: currentMode,
            displayDate: currentDisplayDate,
            weekDates: currentWeekDates,
            calendar: calendar,
            modelContext: modelContext
        )

        guard !Task.isCancelled,
              currentMode == calendarViewMode,
              currentDataRevision == calendarDataRevision,
              calendar.isDate(currentDisplayDate, inSameDayAs: displayDate)
        else { return }

        workDaysByDate = result.workDaysByDate
        workDaysVersion += 1
        loadedInterval = result.interval
        loadedRevision = currentDataRevision
    }
    
    private func shiftDay(by offset: Int) {
        guard let date = calendar.date(byAdding: .day, value: offset, to: selectedDate) else { return }
        openDay(date)
    }

    private func openYearOverview() {
        withAnimation(DS.Animation.navigation) {
            calendarViewMode = .year
            displayDate = displayDate(for: selectedDate, mode: .year)
            slideDirection = .none
        }
    }

    private func openMonth(_ month: Date) {
        let monthStart = CalendarGridLayout.monthDisplayDate(for: month, calendar: calendar)
        let targetDate: Date

        if calendar.isDate(selectedDate, equalTo: monthStart, toGranularity: .month) {
            targetDate = selectedDate
        } else if let navigation = CalendarGridLayout.monthNavigation(
            from: monthStart,
            preferredDay: preferredDayOfMonth,
            by: 0,
            calendar: calendar
        ) {
            targetDate = navigation.selectedDate
        } else {
            targetDate = monthStart
        }

        withAnimation(DS.Animation.navigation) {
            selectDate(targetDate, updatePreferredDay: false)
            displayDate = monthStart
            scrolledMonth = monthStart
            calendarViewMode = .month
            slideDirection = .none
        }
    }

    private func openDay(_ date: Date) {
        let normalizedDate = calendar.startOfDay(for: date)
        withAnimation(DS.Animation.navigation) {
            selectDate(normalizedDate)
            displayDate = normalizedDate
            calendarViewMode = .week
            slideDirection = .none
        }
    }
    
    /// Met la date sélectionnée à aujourd'hui
    private func goToToday() {
        withAnimation(DS.Animation.appear) {
            let today = calendar.startOfDay(for: Date())
            selectDate(today)
            displayDate = displayDate(for: today, mode: calendarViewMode)
            slideDirection = .none
        }
        
    }

    /// Le bouton + suit toujours la période réellement visible. Après un scroll
    /// manuel, il ne peut donc plus créer par erreur une entrée dans l'ancien mois.
    private func beginAddingWorkDay() {
        let targetDate: Date
        switch calendarViewMode {
        case .year:
            let displayedYear = calendar.component(.year, from: displayDate)
            let currentYear = calendar.component(.year, from: Date())
            targetDate = displayedYear == currentYear
                ? calendar.startOfDay(for: Date())
                : (calendar.date(from: DateComponents(year: displayedYear, month: 1, day: 1)) ?? selectedDate)
        case .month:
            if calendar.isDate(selectedDate, equalTo: displayDate, toGranularity: .month) {
                targetDate = selectedDate
            } else if calendar.isDate(displayDate, equalTo: Date(), toGranularity: .month) {
                targetDate = calendar.startOfDay(for: Date())
            } else {
                targetDate = CalendarGridLayout.monthDisplayDate(for: displayDate, calendar: calendar)
            }
        case .week:
            targetDate = visibleWeekDates.contains { calendar.isDate($0, inSameDayAs: selectedDate) }
                ? selectedDate
                : (visibleWeekDates.first ?? displayDate)
        }

        selectDate(targetDate)
        showingAddWorkDay = true
    }

    private func applyFocusedDateIfNeeded() {
        guard let focusedDate else { return }

        let normalizedDate = calendar.startOfDay(for: focusedDate)
        withAnimation(DS.Animation.navigation) {
            calendarViewMode = .month
            selectDate(normalizedDate)
            displayDate = displayDate(for: normalizedDate, mode: .month)
            slideDirection = .none
        }
        self.focusedDate = nil
    }
    
    /// Supprime un WorkDay
    private func deleteWorkDay(_ workDay: WorkDay) {
        let workDayID = workDay.id
        let key = calendar.startOfDay(for: workDay.date)

        do {
            try WorkDayRepository(modelContext: modelContext, calendar: calendar).delete(workDay)
            if workDaysByDate[key]?.contains(where: { $0.id == workDayID }) == true {
                var next = workDaysByDate
                next[key]?.removeAll { $0.id == workDayID }
                if next[key]?.isEmpty == true {
                    next.removeValue(forKey: key)
                }
                workDaysByDate = next
                workDaysVersion += 1
            }
        } catch {
            modelContext.rollback()
            ErrorManager.shared.handle(error, context: "CalendarDeleteWorkDay")
        }
    }
    
    private func findWorkDays(for date: Date) -> [WorkDay] {
        workDaysByDate[calendar.startOfDay(for: date), default: []]
    }

    private func selectDate(_ date: Date, updatePreferredDay: Bool = true) {
        let normalizedDate = calendar.startOfDay(for: date)
        selectedDate = normalizedDate
        if updatePreferredDay {
            preferredDayOfMonth = calendar.component(.day, from: normalizedDate)
        }
    }

    private func displayDate(for date: Date, mode: CalendarViewMode) -> Date {
        switch mode {
        case .year:
            let year = calendar.component(.year, from: date)
            return calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? date
        case .month:
            return CalendarGridLayout.monthDisplayDate(for: date, calendar: calendar)
        case .week:
            return calendar.startOfDay(for: date)
        }
    }
}

// Preview
#Preview {
    NavigationStack {
        CalendarView()
            .modelContainer(for: WorkDay.self, inMemory: true)
    }
}
