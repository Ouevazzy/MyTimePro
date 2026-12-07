import SwiftUI
import SwiftData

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
    @State private var isEditMode = false
    @State private var selectedWorkDays: Set<UUID> = []
    @State private var showingDeleteConfirmation = false
    
    // MARK: - Nouvelles propriétés pour l'optimisation
    @State private var monthWorkDays: [WorkDay] = []
    @State private var filteredWorkDays: [WorkDay] = []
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
                        }
                    }) {
                        Text("action.cancel".localized)
                    }
                }
            }
            
            if isEditMode && !selectedWorkDays.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    // Supprimer
                    Button(action: {
                        showingDeleteConfirmation = true
                    }) {
                        Label("action.delete".localized, systemImage: "trash")
                    }
                    .foregroundStyle(.red)
                }
            } else {
                // Filtre à part, puis le « + » commun à tous les onglets.
                ToolbarItem(placement: .topBarTrailing) {
                    filterButton
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .primaryAction) {
                    AddWorkDayButton(accessibilityIdentifier: "workdays.add") {
                        showAddWorkDayView = true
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
        // « Aujourd'hui » seulement hors du mois en cours.
        var onToday: (@MainActor () -> Void)?
        if !isCurrentMonth {
            onToday = { navigateToCurrentMonth() }
        }
        return PeriodNavigator(
            title: monthYearString,
            previousLabel: "accessibility.previousMonth".localized,
            nextLabel: "accessibility.nextMonth".localized,
            onToday: onToday,
            onPrevious: { navigateToPreviousMonth() },
            onNext: { navigateToNextMonth() }
        )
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
                        // Mode sélection : VoiceOver annonce les journées cochées.
                        .accessibilityAddTraits(isEditMode && selectedWorkDays.contains(workDay.id) ? .isSelected : [])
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
        // VoiceOver : l'icône pleine ne suffit pas, on annonce le type filtré.
        .accessibilityLabel("filter.title".localized)
        .accessibilityValue(selectedType.map { "workDays.filter.active".localized($0.localizedName) } ?? "")
        .accessibilityAddTraits(selectedType != nil ? .isSelected : [])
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
    
    /// Filtre les workDays sur le mois/année sélectionnés (lecture : WorkDaysListLoader.fetchMonth).
    private func filterWorkDaysAsync() {
        loadTask?.cancel()
        searchTask?.cancel()
        isFilteringData = true
        let requestedMonth = visibleMonth

        loadTask = Task { @MainActor in
            guard !Task.isCancelled else { isFilteringData = false; return }

            do {
                guard let filtered = try WorkDaysListLoader.fetchMonth(requestedMonth, in: modelContext) else {
                    isFilteringData = false
                    return
                }
                guard !Task.isCancelled,
                      requestedMonth == visibleMonth
                else {
                    isFilteringData = false
                    return
                }

                readFailed = false
                lastLoadedMonth = requestedMonth
                monthWorkDays = filtered
                cachedMonthlyStats = WorkDaysListLoader.monthlyStats(from: filtered)
                // Recherche en cours : on relance la requête sur tout l'historique.
                if let query = WorkDayHistorySearch.normalizedQuery(searchText) {
                    runHistorySearch(query)
                } else {
                    historySearchQuery = nil
                    applyCurrentFilters(to: filtered)
                }
                self.isFilteringData = false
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
        }
    }
    
    /// Filtre les WorkDays du mois déjà chargé, sans nouveau passage SwiftData.
    private func applyCurrentFilters(to workDays: [WorkDay]) {
        replaceDisplayedWorkDays(with: WorkDaysListLoader.filter(workDays, searchText: searchText, type: selectedType))
    }

    /// Cherche le texte dans tout l'historique (lecture seule) et affiche les résultats
    /// groupés par semaine, comme la liste mensuelle.
    private func runHistorySearch(_ query: String) {
        do {
            guard let results = try WorkDaysListLoader.fetchHistory(query, type: selectedType, in: modelContext) else {
                historySearchQuery = nil
                applyCurrentFilters(to: monthWorkDays)
                return
            }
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
        workDaySections = WorkDaysListLoader.weekSections(from: workDays)
    }
    
    /// Gère la sélection/désélection d'un workDay
    private func toggleSelection(for workDay: WorkDay) {
        if selectedWorkDays.contains(workDay.id) {
            selectedWorkDays.remove(workDay.id)
        } else {
            selectedWorkDays.insert(workDay.id)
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

    /// Exécute la suppression par lot des journées sélectionnées
    private func performBatchDelete() {
        let workDaysToDelete = filteredWorkDays.filter { selectedWorkDays.contains($0.id) }

        // Suppression, rapprochement et sauvegarde en une fois
        do {
            try WorkDayRepository(modelContext: modelContext).delete(workDaysToDelete)
            
            // Réinitialiser la sélection et quitter le mode édition
            withAnimation(DS.Animation.interactive) {
                selectedWorkDays.removeAll()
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
            cachedMonthlyStats = WorkDaysListLoader.monthlyStats(from: monthWorkDays)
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
        }
    }
    
    /// Naviguer vers le mois suivant
    private func navigateToNextMonth() {
        if let nextMonth = visibleMonth.addingMonths(1) {
            clearSelection()
            visibleMonth = nextMonth
        }
    }
    
    /// Revenir au mois courant
    private func navigateToCurrentMonth() {
        clearSelection()
        visibleMonth = WorkDayMonthSelection(date: Date())
    }

    private func clearSelection() {
        selectedWorkDays.removeAll()
        isEditMode = false
    }
    
    /// Affichage du mois et de l'année sélectionnés
    private var monthYearString: String {
        visibleMonth.startDate.formatted(.dateTime.month(.wide).year())
    }
}

// MARK: - Preview
#Preview {
    NavigationStack {
        WorkDaysListView()
            .modelContainer(for: WorkDay.self, inMemory: true)
    }
}
