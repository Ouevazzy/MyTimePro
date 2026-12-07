import SwiftUI
import SwiftData

private struct WorkDayListSection: Identifiable {
    let date: Date
    let days: [WorkDay]

    var id: Date { date }
}

struct WorkDayMonthSelection: Hashable {
    let startDate: Date
    let year: Int
    let month: Int

    init(date: Date, calendar: Calendar = .current) {
        let components = calendar.dateComponents([.year, .month], from: date)
        let normalizedDate = calendar.date(from: DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: components.year,
            month: components.month,
            day: 1
        )) ?? calendar.startOfDay(for: date)

        startDate = calendar.startOfDay(for: normalizedDate)
        year = components.year ?? calendar.component(.year, from: startDate)
        month = components.month ?? calendar.component(.month, from: startDate)
    }

    func addingMonths(_ value: Int, calendar: Calendar = .current) -> WorkDayMonthSelection? {
        guard let date = calendar.date(byAdding: .month, value: value, to: startDate) else {
            return nil
        }

        return WorkDayMonthSelection(date: date, calendar: calendar)
    }

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        calendar.component(.year, from: date) == year &&
        calendar.component(.month, from: date) == month
    }

    /// Date proposée par le bouton + : aujourd'hui si le mois affiché contient aujourd'hui,
    /// sinon le 1er du mois affiché (même règle que CalendarView.beginAddingWorkDay).
    func defaultEntryDate(today: Date = Date(), calendar: Calendar = .current) -> Date {
        contains(today, calendar: calendar) ? calendar.startOfDay(for: today) : startDate
    }
}

/// Recherche dans tout l'historique : la liste ne charge qu'un mois, la recherche
/// interroge la base entière (note et libellé du type), des plus récentes aux plus anciennes.
enum WorkDayHistorySearch {
    /// Plafond de résultats : une recherche très large reste rapide à afficher.
    static let fetchLimit = 300

    /// Texte cherché sans espaces de bord, ou nil s'il est vide.
    static func normalizedQuery(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Types dont le libellé traduit contient le texte cherché. Le libellé n'est pas
    /// enregistré en base : on le convertit en `typeRawValue` avant la requête.
    static func matchingTypeRawValues(
        for query: String,
        typeLabel: (WorkDayType) -> String = { $0.localizedName }
    ) -> [String] {
        WorkDayType.allCases
            .filter { typeLabel($0).localizedStandardContains(query) }
            .map(\.rawValue)
    }

    /// Requête sur tout l'historique, insensible à la casse et aux accents
    /// (`localizedStandardContains`), triée par date décroissante.
    /// Renvoie nil si le texte est vide : la liste garde alors son affichage mensuel.
    static func descriptor(
        for text: String,
        type: WorkDayType? = nil,
        typeLabel: (WorkDayType) -> String = { $0.localizedName },
        fetchLimit: Int = WorkDayHistorySearch.fetchLimit
    ) -> FetchDescriptor<WorkDay>? {
        guard let query = normalizedQuery(text) else { return nil }
        let typeRawValues = matchingTypeRawValues(for: query, typeLabel: typeLabel)

        let predicate: Predicate<WorkDay>
        if let requiredType = type?.rawValue {
            predicate = #Predicate<WorkDay> { workDay in
                !workDay.isDeleted &&
                workDay.typeRawValue == requiredType &&
                ((workDay.note?.localizedStandardContains(query) ?? false) ||
                 typeRawValues.contains(workDay.typeRawValue))
            }
        } else {
            predicate = #Predicate<WorkDay> { workDay in
                !workDay.isDeleted &&
                ((workDay.note?.localizedStandardContains(query) ?? false) ||
                 typeRawValues.contains(workDay.typeRawValue))
            }
        }

        var descriptor = FetchDescriptor<WorkDay>(
            predicate: predicate,
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = fetchLimit
        return descriptor
    }
}

struct WorkDaysListView: View {
    // MARK: - Environment & Properties
    @Environment(\.modelContext) private var modelContext
    var startInSearch: Bool = false
    
    // MARK: - State
    @State private var showAddWorkDayView = false
    @State private var selectedWorkDay: WorkDay?
    @State private var visibleMonth = WorkDayMonthSelection(date: Date())
    @State private var searchText = ""
    @State private var isSearching = false
    @State private var showingFilters = false
    @State private var selectedType: WorkDayType? = nil
    @State private var animateList = false
    @State private var isEditMode = false
    @State private var selectedWorkDays: Set<UUID> = []
    @State private var selectedDates: Set<Date> = []
    @State private var showingDeleteConfirmation = false
    
    // MARK: - Nouvelles propriétés pour l'optimisation
    @State private var monthWorkDays: [WorkDay] = []
    @State private var filteredWorkDays: [WorkDay] = []
    @State private var groupedWorkDays: [Date: [WorkDay]] = [:]
    @State private var workDaySections: [WorkDayListSection] = []
    @State private var readFailed = false
    @State private var lastLoadedMonth: WorkDayMonthSelection?
    @State private var isFilteringData = false
    @State private var cachedMonthlyStats: (totalHours: Double, overtimeSeconds: Int, totalBonus: Double) = (0, 0, 0)
    @State private var loadTask: Task<Void, Never>?
    @State private var searchTask: Task<Void, Never>?
    /// Texte dont les résultats (tout l'historique) sont affichés ; nil = affichage mensuel.
    @State private var historySearchQuery: String?

    // MARK: - Computed Properties
    private var isHistorySearch: Bool {
        historySearchQuery != nil
    }

    private var currentMonth: Int {
        visibleMonth.month
    }

    private var selectedYear: Int {
        visibleMonth.year
    }

    private var isCurrentMonth: Bool {
        visibleMonth.contains(Date())
    }
    
    private var hasFilterActive: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedType != nil
    }
    
    private var noResults: Bool {
        workDaySections.isEmpty
    }

    private var defaultNewWorkDayDate: Date {
        visibleMonth.defaultEntryDate()
    }

    // MARK: - Body
    var body: some View {
        VStack(spacing: 0) {
            // Pendant une recherche, les résultats couvrent tout l'historique :
            // la navigation par mois laisse place à un en-tête qui le dit.
            if isHistorySearch {
                historySearchHeader
            } else {
                monthNavigationHeader
            }

            if !isSearching && (!readFailed || visibleMonth == lastLoadedMonth) {
                MonthlyStatsHeader(stats: cachedMonthlyStats)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if readFailed {
                Text("workdays.readError".localized)
                Button("action.retry".localized) { filterWorkDaysAsync() }
            }
            // Indicateur seulement tant qu'aucune donnée n'est chargée pour ce mois :
            // un rechargement garde la liste affichée et la met à jour en place.
            if isFilteringData && lastLoadedMonth != visibleMonth {
                ProgressView("loading".localized)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if readFailed && (lastLoadedMonth != visibleMonth || noResults) {
                Spacer()
            } else if noResults {
                emptyStateView
            } else {
                workDaysList
            }
        }
        .accessibilityIdentifier("workdays.content")
        .dsScreenBackground(.blue)
        .navigationTitle("workDay.title".localized)
        .searchable(
            text: $searchText,
            isPresented: $isSearching,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "search.placeholder".localized
        )
        .searchSuggestions {
            ForEach(WorkDayType.allCases, id: \.self) { type in
                Label(type.localizedName, systemImage: type.icon)
                    .searchCompletion(type.localizedName)
            }
        }
        .sensoryFeedback(.selection, trigger: selectedWorkDays.count)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !isEditMode {
                    Button(action: {
                        withAnimation(DS.Animation.interactive) {
                            isEditMode = true
                        }
                    }) {
                        Text("action.select".localized)
                    }
                    .disabled(filteredWorkDays.isEmpty)
                } else {
                    Button(action: {
                        withAnimation(DS.Animation.interactive) {
                            isEditMode = false
                            selectedWorkDays.removeAll()
                            selectedDates.removeAll()
                        }
                    }) {
                        Text("action.cancel".localized)
                    }
                }
            }
            
            ToolbarItem(placement: .primaryAction) {
                if isEditMode && !selectedWorkDays.isEmpty {
                    // Supprimer
                    Button(action: {
                        showingDeleteConfirmation = true
                    }) {
                        Label("action.delete".localized, systemImage: "trash")
                    }
                    .foregroundStyle(.red)
            } else {
                    HStack(spacing: 16) {
                        filterButton
                        addButton
                    }
                }
            }
        }
        // L'enregistrement d'une fiche publie `.workDaysDidChange` : la liste se
        // recharge alors d'elle-même ; « Annuler » ne déclenche aucune relecture.
        .sheet(isPresented: $showAddWorkDayView) {
            NavigationStack {
                AddEditWorkDayView(workDay: WorkDay(date: defaultNewWorkDayDate, type: .work))
            }
        }
        .sheet(item: $selectedWorkDay) { workDay in
            NavigationStack {
                AddEditWorkDayView(workDay: workDay)
            }
        }
        .alert("delete.confirm.title".localized, isPresented: $showingDeleteConfirmation) {
            Button("action.cancel".localized, role: .cancel) { }
            Button("action.delete".localized, role: .destructive) {
                performBatchDelete()
            }
        } message: {
            Text("delete.confirm.message".localized(selectedWorkDays.count))
        }
        .sheet(isPresented: $showingFilters) {
            NavigationStack {
                filterSheetContent
                    .navigationTitle("filter.title".localized)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            if selectedType != nil {
                                Button("filter.clear".localized) {
                                    withAnimation(DS.Animation.micro) {
                                        selectedType = nil
                                        showingFilters = false
                                        applySearchAndTypeFilterAsync()
                                    }
                                }
                                .foregroundStyle(.red)
                            }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("action.done".localized) {
                                showingFilters = false
                            }
                            .fontWeight(.semibold)
                        }
                    }
            }
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .withErrorHandling()
        .onAppear {
            Analytics.shared.logScreenView("workDays")
            if startInSearch && !isSearching {
                isSearching = true
            }
            filterWorkDaysAsync()
        }
        .onChange(of: visibleMonth) { _, _ in
            filterWorkDaysAsync()
        }
        // Saisie, suppression ou import iCloud : relecture du mois (lecture seule).
        .onReceive(NotificationCenter.default.publisher(for: .workDaysDidChange)) { _ in
            filterWorkDaysAsync()
        }
        .onChange(of: searchText) { _, _ in
            applySearchAndTypeFilterAsync()
        }
        .onChange(of: selectedType) { _, _ in
            applySearchAndTypeFilterAsync()
        }
        .onDisappear {
            loadTask?.cancel()
            searchTask?.cancel()
        }
    }
    
    // MARK: - Components
    private var monthNavigationHeader: some View {
        HStack {
            Button { navigateToPreviousMonth() } label: {
                Image(systemName: "chevron.left")
                    .font(.title3)
                    .fontWeight(.semibold)
                    .frame(width: DS.Touch.minSize, height: DS.Touch.minSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.glass)
            .accessibilityLabel("accessibility.previousMonth".localized)

            Spacer()

            VStack(spacing: DS.Spacing.xs) {
                Text(monthYearString)
                    .font(.headline)
                    .fontWeight(.semibold)
                    .contentTransition(.numericText())

                if !isCurrentMonth {
                    Button { navigateToCurrentMonth() } label: {
                        Label("calendar.today".localized, systemImage: "calendar.badge.clock")
                            .font(.caption)
                            .foregroundStyle(.blue)
                            .padding(.horizontal, DS.Spacing.sm)
                            .padding(.vertical, DS.Spacing.xs)
                    }
                    .buttonStyle(.glass)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .animation(DS.Animation.navigation, value: isCurrentMonth)

            Spacer()

            Button { navigateToNextMonth() } label: {
                Image(systemName: "chevron.right")
                    .font(.title3)
                    .fontWeight(.semibold)
                    .frame(width: DS.Touch.minSize, height: DS.Touch.minSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.glass)
            .accessibilityLabel("accessibility.nextMonth".localized)
        }
        .padding(.vertical, DS.Spacing.sm)
        .padding(.horizontal)
        // Même fond que la liste : pas de bande grise sur fond noir en mode sombre.
        .background(Color(.systemGroupedBackground))
    }

    /// En-tête court des résultats de recherche (tout l'historique).
    private var historySearchHeader: some View {
        Label("workDays.search.allHistory".localized, systemImage: "clock.arrow.circlepath")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(DS.Colors.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, DS.Spacing.sm)
            .padding(.horizontal, DS.Spacing.lg)
            .background(Color(.systemGroupedBackground))
            .accessibilityAddTraits(.isHeader)
    }

    private var workDaysList: some View {
        List {
            ForEach(workDaySections) { section in
                let days = section.days

                Section(header: WeekSectionHeader(
                    weekStart: section.date,
                    totalHours: days.reduce(0) { $0 + $1.totalHours },
                    overtimeSeconds: days.reduce(0) { $0 + $1.overtimeSeconds },
                    showsYear: isHistorySearch,
                    isEditMode: isEditMode,
                    isSelected: !days.isEmpty && days.allSatisfy { selectedWorkDays.contains($0.id) },
                    onToggleSelection: {
                        toggleWeekSelection(days)
                    }
                )) {
                    ForEach(days) { workDay in
                        WorkDayRow(
                            workDay: workDay,
                            showsOvertime: true,
                            isSelected: selectedWorkDays.contains(workDay.id),
                            isEditMode: isEditMode
                        )
                        .equatable()
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .onTapGesture {
                            if isEditMode {
                                toggleSelection(for: workDay)
                            } else {
                                selectedWorkDay = workDay
                            }
                        }
                        // Pas de suppression au balayage complet : un geste trop long
                        // effaçait la journée d'un coup ; il faut toucher « Supprimer ».
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                withAnimation(DS.Animation.interactive) {
                                    deleteWorkDay(workDay)
                                }
                            } label: {
                                Label("action.delete".localized, systemImage: "trash")
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .refreshable {
            // Rafraîchir les données en gardant la liste affichée
            filterWorkDaysAsync()
            _ = await loadTask?.value
        }
        .environment(\.editMode, isEditMode ? .constant(.active) : .constant(.inactive))
    }
    
    private var emptyStateView: some View {
        EmptyStateView(
            icon: hasFilterActive ? "text.magnifyingglass" : "calendar.badge.plus",
            title: hasFilterActive ? "empty.noResults.title".localized : "empty.noWorkDays.title".localized,
            subtitle: hasFilterActive
                ? "empty.noResults.message".localized
                : "empty.noWorkDays.message".localized,
            actionTitle: hasFilterActive ? "empty.noResults.action".localized : "empty.noWorkDays.action".localized,
            action: {
                if hasFilterActive {
                    withAnimation(DS.Animation.appear) {
                        searchText = ""
                        isSearching = false
                        selectedType = nil
                        showingFilters = false
                        applySearchAndTypeFilterAsync()
                    }
                } else {
                    showAddWorkDayView = true
                }
            },
            iconColors: hasFilterActive ? [.orange, .red] : [.blue, .purple]
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var addButton: some View {
        Button(action: {
            showAddWorkDayView = true
        }) {
            Image(systemName: "plus.circle.fill")
                .font(.title3)
        }
    }
    
    /// Bouton qui ouvre/ferme le panneau de filtres
    private var filterButton: some View {
        Button(action: {
            withAnimation(DS.Animation.interactive) {
                showingFilters.toggle()
            }
        }) {
            Image(systemName: hasFilterActive
                  ? "line.3.horizontal.decrease.circle.fill"
                  : "line.3.horizontal.decrease.circle")
                .font(.title3)
                .foregroundStyle(hasFilterActive ? .blue : .secondary)
        }
    }
    
    private var filterSheetContent: some View {
        List {
            Section {
                TypeFilterButton(
                    type: nil,
                    selectedType: $selectedType,
                    icon: "list.bullet",
                    color: .secondary
                ) {
                    withAnimation(DS.Animation.micro) { showingFilters = false }
                }
                ForEach(WorkDayType.allCases, id: \.self) { type in
                    TypeFilterButton(
                        type: type,
                        selectedType: $selectedType,
                        icon: type.icon,
                        color: type.color
                    ) {
                        withAnimation(DS.Animation.micro) { showingFilters = false }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }
    
    // MARK: - Helper Methods
    
    /// Filtre les workDays sur le mois/année sélectionnés.
    /// ✅ Perf Apple WWDC23: FetchDescriptor ciblé avec prédicat SQL au lieu de filter() en mémoire.
    /// propertiesToFetch: seuls les champs nécessaires à l'affichage sont chargés.
    private func filterWorkDaysAsync() {
        loadTask?.cancel()
        searchTask?.cancel()
        isFilteringData = true
        let requestedMonth = visibleMonth

        loadTask = Task { @MainActor in
            guard !Task.isCancelled else { isFilteringData = false; return }
            let calendar = Calendar.current
            guard let startOfMonth = calendar.date(from: DateComponents(year: requestedMonth.year, month: requestedMonth.month, day: 1)),
                  let endOfMonth = calendar.date(byAdding: .month, value: 1, to: startOfMonth) else {
                isFilteringData = false
                return
            }

            do {
                // ✅ Prédicat SQL : filtré en base, pas en mémoire
                var descriptor = FetchDescriptor<WorkDay>(
                    predicate: #Predicate<WorkDay> { workDay in
                        workDay.date >= startOfMonth &&
                        workDay.date < endOfMonth &&
                        !workDay.isDeleted
                    },
                    sortBy: [SortDescriptor(\.date, order: .reverse)]
                )

                // ✅ propertiesToFetch : charge uniquement les champs utilisés dans la liste
                // Les champs non listés sont chargés à la demande (faulting automatique)
                descriptor.propertiesToFetch = [
                    \.id, \.date, \.typeRawValue, \.totalHours,
                    \.overtimeSeconds, \.bonusAmount, \.note,
                    \.startTime, \.endTime, \.breakDuration,
                    \.isDeleted, \.modifiedAt
                ]

                let filtered = try modelContext.fetch(descriptor)
                guard !Task.isCancelled,
                      requestedMonth == visibleMonth
                else {
                    isFilteringData = false
                    return
                }

                readFailed = false
                lastLoadedMonth = requestedMonth
                monthWorkDays = filtered
                cachedMonthlyStats = monthlyStats(from: filtered)
                // Recherche en cours : on relance la requête sur tout l'historique.
                if let query = WorkDayHistorySearch.normalizedQuery(searchText) {
                    runHistorySearch(query)
                } else {
                    historySearchQuery = nil
                    applyCurrentFilters(to: filtered)
                }
                self.isFilteringData = false

                withAnimation(DS.Animation.appear) { self.animateList = true }

            } catch {
                AppLogger.error("WorkDays fetch failed", category: AppLogger.general, error: error)
                self.readFailed = true
                self.isFilteringData = false
            }
        }
    }
    
    /// Applique les filtres de recherche et de type
    private func applySearchAndTypeFilterAsync() {
        searchTask?.cancel()
        let searchSnapshot = searchText

        searchTask = Task { @MainActor in
            if !searchSnapshot.isEmpty {
                try? await Task.sleep(for: .milliseconds(180))
            }
            guard !Task.isCancelled else { return }
            if let query = WorkDayHistorySearch.normalizedQuery(searchSnapshot) {
                // Texte saisi : recherche dans tout l'historique.
                runHistorySearch(query)
            } else {
                // Sans texte : filtre par type sur le mois chargé, comme avant.
                historySearchQuery = nil
                applyCurrentFilters(to: monthWorkDays)
            }

            // Animer l'apparition progressive des éléments
            withAnimation(DS.Animation.appear) {
                self.animateList = true
            }
        }
    }
    
    /// Filtre les WorkDays du mois déjà chargé, sans nouveau passage SwiftData.
    private func filterWorkDaysWithSearchAndType(_ workDays: [WorkDay]) -> [WorkDay] {
        let normalizedSearchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return workDays.filter { workDay in
            let matchesType = selectedType == nil || workDay.type == selectedType
            let matchesSearch = normalizedSearchText.isEmpty ||
                (workDay.note?.localizedStandardContains(normalizedSearchText) ?? false) ||
                workDay.type.localizedName.localizedStandardContains(normalizedSearchText)

            return matchesType && matchesSearch
        }
    }

    private func applyCurrentFilters(to workDays: [WorkDay]) {
        replaceDisplayedWorkDays(with: filterWorkDaysWithSearchAndType(workDays))
    }

    /// Cherche le texte dans tout l'historique (lecture seule) et affiche les résultats
    /// groupés par semaine, comme la liste mensuelle.
    private func runHistorySearch(_ query: String) {
        guard var descriptor = WorkDayHistorySearch.descriptor(for: query, type: selectedType) else {
            historySearchQuery = nil
            applyCurrentFilters(to: monthWorkDays)
            return
        }
        descriptor.propertiesToFetch = [
            \.id, \.date, \.typeRawValue, \.totalHours,
            \.overtimeSeconds, \.bonusAmount, \.note,
            \.startTime, \.endTime, \.breakDuration,
            \.isDeleted, \.modifiedAt
        ]

        do {
            let results = try modelContext.fetch(descriptor)
            historySearchQuery = query
            replaceDisplayedWorkDays(with: results)
        } catch {
            // Repli : recherche dans le mois chargé, comme avant.
            AppLogger.error("WorkDays history search failed", category: AppLogger.general, error: error)
            historySearchQuery = nil
            applyCurrentFilters(to: monthWorkDays)
        }
    }

    private func replaceDisplayedWorkDays(with workDays: [WorkDay]) {
        filteredWorkDays = workDays

        let grouped = Dictionary(grouping: workDays) { dayOnly(from: $0.date) }
        groupedWorkDays = grouped
        // Sections par semaine : on voit plus de jours à l'écran et le total de chaque semaine.
        let calendar = Calendar.current
        let byWeek = Dictionary(grouping: workDays) { workDay in
            calendar.dateInterval(of: .weekOfYear, for: workDay.date)?.start ?? dayOnly(from: workDay.date)
        }
        workDaySections = byWeek.keys.sorted(by: >).map { weekStart in
            WorkDayListSection(
                date: weekStart,
                days: byWeek[weekStart, default: []].sorted { $0.date > $1.date }
            )
        }
    }

    private func monthlyStats(from workDays: [WorkDay]) -> (totalHours: Double, overtimeSeconds: Int, totalBonus: Double) {
        var totalHours = 0.0
        var overtimeSeconds = 0
        var totalBonus = 0.0

        for workDay in workDays {
            totalHours += workDay.totalHours
            overtimeSeconds += workDay.overtimeSeconds
            totalBonus += workDay.bonusAmount
        }

        return (totalHours, overtimeSeconds, totalBonus)
    }
    
    /// Gère la sélection/désélection d'un workDay
    private func toggleSelection(for workDay: WorkDay) {
        if selectedWorkDays.contains(workDay.id) {
            selectedWorkDays.remove(workDay.id)
            // Vérifier si nous devons aussi retirer la date du Set selectedDates
            let dayDate = dayOnly(from: workDay.date)
            if let daysForDate = groupedWorkDays[dayDate] {
                let allDayIdsSelected = daysForDate.allSatisfy {
                    selectedWorkDays.contains($0.id)
                }
                if !allDayIdsSelected {
                    selectedDates.remove(dayDate)
                }
            }
        } else {
            selectedWorkDays.insert(workDay.id)
            // Vérifier si nous devons ajouter la date au Set selectedDates
            let dayDate = dayOnly(from: workDay.date)
            if let daysForDate = groupedWorkDays[dayDate] {
                let allDayIdsSelected = daysForDate.allSatisfy {
                    selectedWorkDays.contains($0.id) || $0.id == workDay.id
                }
                if allDayIdsSelected {
                    selectedDates.insert(dayDate)
                }
            }
        }
    }
    
    /// Sélectionne ou désélectionne toutes les entrées d'une semaine.
    private func toggleWeekSelection(_ workDays: [WorkDay]) {
        let allSelected = workDays.allSatisfy { selectedWorkDays.contains($0.id) }
        for workDay in workDays {
            if allSelected {
                selectedWorkDays.remove(workDay.id)
            } else {
                selectedWorkDays.insert(workDay.id)
            }
        }
    }

    /// Gère la sélection/désélection d'une journée entière
    private func toggleDateSelection(_ date: Date, _ workDays: [WorkDay]) {
        // Vérifier si la date est déjà sélectionnée
        if selectedDates.contains(date) {
            // Désélectionner tous les WorkDay pour cette date
            selectedDates.remove(date)
            for workDay in workDays {
                selectedWorkDays.remove(workDay.id)
            }
        } else {
            // Sélectionner tous les WorkDay pour cette date
            selectedDates.insert(date)
            for workDay in workDays {
                selectedWorkDays.insert(workDay.id)
            }
        }
    }

    /// Exécute la suppression par lot des journées sélectionnées
    private func performBatchDelete() {
        let workDaysToDelete = filteredWorkDays.filter { selectedWorkDays.contains($0.id) }

        // Suppression, rapprochement et sauvegarde en une fois
        do {
            try WorkDayRepository(modelContext: modelContext).delete(workDaysToDelete)
            
            // Réinitialiser la sélection et quitter le mode édition
            withAnimation(DS.Animation.interactive) {
                selectedWorkDays.removeAll()
                selectedDates.removeAll()
                isEditMode = false
            }
            
            // Réactualiser la liste après suppression
            filterWorkDaysAsync()
            
        } catch {
            modelContext.rollback()
            ErrorManager.shared.handle(error, context: "BatchDeleteWorkDays")
        }
    }
    
    /// Supprime un WorkDay
    private func deleteWorkDay(_ workDay: WorkDay) {
        let workDayID = workDay.id

        // Suppression, rapprochement et sauvegarde
        do {
            try WorkDayRepository(modelContext: modelContext).delete(workDay)
            
            // Actualiser la liste filtrée et le groupement
            monthWorkDays.removeAll { $0.id == workDayID }
            cachedMonthlyStats = monthlyStats(from: monthWorkDays)
            // Retire l'entrée de ce qui est affiché (mois ou résultats de recherche).
            replaceDisplayedWorkDays(with: filteredWorkDays.filter { $0.id != workDayID })
            
        } catch {
            modelContext.rollback()
            ErrorManager.shared.handle(error, context: "DeleteWorkDay")
        }
    }
    
    /// Naviguer vers le mois précédent
    private func navigateToPreviousMonth() {
        if let previousMonth = visibleMonth.addingMonths(-1) {
            clearSelection()
            visibleMonth = previousMonth
            animateList = false
        }
    }
    
    /// Naviguer vers le mois suivant
    private func navigateToNextMonth() {
        if let nextMonth = visibleMonth.addingMonths(1) {
            clearSelection()
            visibleMonth = nextMonth
            animateList = false
        }
    }
    
    /// Revenir au mois courant
    private func navigateToCurrentMonth() {
        clearSelection()
        visibleMonth = WorkDayMonthSelection(date: Date())
        animateList = false
    }

    private func clearSelection() {
        selectedWorkDays.removeAll()
        selectedDates.removeAll()
        isEditMode = false
    }
    
    /// Normalise la date à 00:00 (début de journée)
    private func dayOnly(from date: Date) -> Date {
        Calendar.current.startOfDay(for: date)
    }
    
    /// Vérifie si une date correspond à "aujourd'hui"
    private func isToday(_ date: Date) -> Bool {
        Calendar.current.isDateInToday(date)
    }
    
    /// Formatage de la date pour l'entête de section
    private func formatSectionDate(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }
    
    /// Affichage du mois et de l'année sélectionnés
    private var monthYearString: String {
        visibleMonth.startDate.formatted(.dateTime.month(.wide).year())
    }
}

// MARK: - Custom Views

/// En-tête d'une semaine : numéro, dates, total des heures et solde.
struct WeekSectionHeader: View {
    let weekStart: Date
    let totalHours: Double
    let overtimeSeconds: Int
    /// Ajoute l'année aux dates : utile quand la liste couvre tout l'historique.
    var showsYear: Bool = false
    var isEditMode: Bool = false
    var isSelected: Bool = false
    var onToggleSelection: (() -> Void)? = nil

    private var weekNumber: Int {
        Calendar.current.component(.weekOfYear, from: weekStart)
    }

    private var rangeText: String {
        let end = Calendar.current.date(byAdding: .day, value: 6, to: weekStart) ?? weekStart
        let endText = showsYear
            ? end.formatted(.dateTime.day().month(.abbreviated).year())
            : end.formatted(.dateTime.day().month(.abbreviated))
        return "\(weekStart.formatted(.dateTime.day().month(.abbreviated))) – \(endText)"
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.sm) {
            if isEditMode {
                Button {
                    onToggleSelection?()
                } label: {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? .blue : .gray)
                        .font(.title3)
                }
                .transition(.scale.combined(with: .opacity))
            }

            VStack(alignment: .leading, spacing: 0) {
                Text("workDays.week.title".localized(weekNumber))
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                Text(rangeText)
                    .font(.caption)
                    .foregroundStyle(DS.Colors.secondaryText)
            }

            Spacer()

            Text(WorkTimeCalculations.formattedHoursTruncated(totalHours))
                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Color.primary)

            if overtimeSeconds != 0 {
                let signedBalance = WorkTimeCalculations.formattedSignedSecondsRounded(overtimeSeconds)
                Text(signedBalance)
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(overtimeSeconds > 0 ? DS.Colors.positive : DS.Colors.negative)
                    // VoiceOver : libellé selon le signe, puis le solde signé.
                    .accessibilityLabel(overtimeSeconds > 0 ? "stats.overtimeHours".localized : "stats.missingHours".localized)
                    .accessibilityValue(WorkTimeCalculations.spokenSeconds(overtimeSeconds))
            }
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
    }
}

struct WorkDayRow: View, Equatable {
    let workDay: WorkDay
    var showsOvertime: Bool = true
    var isSelected: Bool = false
    var isEditMode: Bool = false

    // Comparaison basée sur les valeurs affichées — SwiftUI skip le re-render si rien n'a changé
    static func == (lhs: WorkDayRow, rhs: WorkDayRow) -> Bool {
        lhs.workDay.id == rhs.workDay.id &&
        lhs.workDay.modifiedAt == rhs.workDay.modifiedAt &&
        lhs.showsOvertime == rhs.showsOvertime &&
        lhs.isSelected == rhs.isSelected &&
        lhs.isEditMode == rhs.isEditMode
    }

    private var isToday: Bool {
        Calendar.current.isDateInToday(workDay.date)
    }

    /// « 7:15 – 16:30 · Pause 1h00 · note » : ce qu'on vérifie d'un coup d'œil.
    private var detailText: String? {
        var parts: [String] = []
        if let start = workDay.startTime, let end = workDay.endTime {
            parts.append("\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))")
            if workDay.type == .work && workDay.breakDuration > 0 {
                parts.append("timer.breakLabel".localized(WorkTimeCalculations.formattedTimeInterval(workDay.breakDuration)))
            }
        }
        if let note = workDay.note, !note.isEmpty {
            parts.append(note)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: DS.Spacing.md) {
            if isEditMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.blue : Color.secondary)
                    .font(.title3)
                    .animation(DS.Animation.micro, value: isSelected)
            }

            // Jour de la semaine et numéro du jour
            VStack(spacing: 0) {
                Text(workDay.date.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.caption2.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(isToday ? Color.blue : DS.Colors.secondaryText)
                Text(workDay.date.formatted(.dateTime.day()))
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(isToday ? Color.blue : Color.primary)
            }
            .frame(width: 40)

            // Liseré de la couleur du type : les absences ressortent sans badge
            Capsule()
                .fill(workDay.type.color)
                .frame(width: 3)
                .padding(.vertical, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: DS.Spacing.sm) {
                    if workDay.type == .work {
                        Text(workDay.formattedTotalHours)
                            .font(.system(.body, design: .rounded))
                            .fontWeight(.medium)
                            .monospacedDigit()
                    } else {
                        // HStack plutôt que Label : dans une List, Label agrandit l'icône.
                        // Couleur du type sur l'icône seulement : teal et mint sont trop clairs
                        // pour du texte (contraste < 3:1 sur fond clair), le libellé reste en .primary.
                        HStack(spacing: 6) {
                            Image(systemName: workDay.type.icon)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(workDay.type.color)
                                .accessibilityHidden(true)
                            Text(workDay.type.localizedName)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                        }
                    }

                    Spacer()

                    if showsOvertime && workDay.type == .work && workDay.overtimeSeconds != 0 {
                        Text(WorkTimeCalculations.formattedSignedSecondsRounded(workDay.overtimeSeconds))
                            .foregroundStyle(workDay.overtimeSeconds > 0 ? DS.Colors.positive : DS.Colors.negative)
                            .font(.system(.callout, design: .rounded))
                            .fontWeight(.medium)
                            .monospacedDigit()
                    }

                    if workDay.bonusAmount > 0 {
                        Text("+" + (workDay.bonusAmount).decimalText(0))
                            .foregroundStyle(Color.orange)
                            .font(.callout)
                            .fontWeight(.medium)
                    }
                }

                if let detail = detailText {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
        .background(isSelected ? Color.blue.opacity(0.08) : Color.clear)
        .animation(DS.Animation.micro, value: isSelected)
    }
}

struct MonthlyStatsHeader: View {
    let stats: (totalHours: Double, overtimeSeconds: Int, totalBonus: Double)

    var body: some View {
        HStack(spacing: DS.Spacing.md) {
            Label {
                Text(WorkTimeCalculations.formattedHoursTruncated(stats.totalHours))
                    .font(.system(.subheadline, design: .rounded))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            } icon: {
                Image(systemName: "clock.fill")
                    .foregroundStyle(.blue)
            }

            Divider()
                .frame(height: 16)

            Label {
                Text(WorkTimeCalculations.formattedSecondsTruncated(stats.overtimeSeconds))
                    .font(.system(.subheadline, design: .rounded))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(stats.overtimeSeconds >= 0 ? DS.Colors.positive : DS.Colors.negative)
                    .contentTransition(.numericText(countsDown: stats.overtimeSeconds < 0))
            } icon: {
                Image(systemName: stats.overtimeSeconds >= 0 ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                    .foregroundStyle(stats.overtimeSeconds >= 0 ? DS.Colors.positive : DS.Colors.negative)
            }

            if stats.totalBonus > 0 {
                Divider()
                    .frame(height: 16)
                Label {
                    Text((stats.totalBonus).decimalText(0))
                        .font(.system(.subheadline, design: .rounded))
                        .fontWeight(.semibold)
                        .foregroundStyle(.orange)
                        .contentTransition(.numericText())
                } icon: {
                    Image(systemName: "dollarsign.circle.fill")
                        .foregroundStyle(.orange)
                }
            }

            Spacer()
        }
        .padding(.horizontal, DS.Spacing.lg)
        .padding(.vertical, DS.Spacing.sm)
        .background(Color(.systemGroupedBackground))
    }
}

struct TypeFilterButton: View {
    let type: WorkDayType?
    @Binding var selectedType: WorkDayType?
    let icon: String
    let color: Color
    let onSelect: () -> Void
    
    private var isSelected: Bool {
        if type == nil {
            return selectedType == nil
        } else {
            return type == selectedType
        }
    }
    
    var body: some View {
        Button(action: {
            withAnimation(DS.Animation.micro) {
                selectedType = type
                onSelect()
            }
        }) {
            HStack {
                Image(systemName: icon)
                    .foregroundStyle(color)
                    .frame(width: 24, height: 24)
                
                Text(type?.localizedName ?? "filter.all".localized)
                    .fontWeight(isSelected ? .semibold : .regular)
                
                Spacer()
                
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.blue)
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .background(isSelected ? Color.blue.opacity(0.1) : Color.clear)
            .cornerRadius(8)
        }
        .buttonStyle(PlainButtonStyle())
    }
}

// MARK: - Preview
#Preview {
    NavigationStack {
        WorkDaysListView()
            .modelContainer(for: WorkDay.self, inMemory: true)
    }
}
