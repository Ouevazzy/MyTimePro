import SwiftUI
import SwiftData
import PDFKit

struct PDFExportView: View {
    // Type d'exportation et format
    let type: ExportType
    @Binding var format: ExportFormat
    @Binding var selectedYear: Int
    @Binding var selectedMonth: Int
    @Binding var userCompany: String
    
    // Environnement et état
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    // ✅ Plus de @Query global : les journées ne sont lues qu'au moment
    // de la génération, limitées à la période et aux congés (le @Query
    // observait tous les WorkDay et ré-évaluait la vue à chaque frappe).

    @State private var isGenerating = false
    @State private var generatedDocumentData: Data?
    @State private var shareURL: URL?
    @State private var errorMessage: String?
    @State private var showingErrorAlert = false
    @State private var includeCharts = true
    @State private var useDecimalHoursForExport: Bool = UserSettings.shared.useDecimalHours
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case company
    }
    
    // Date actuelle basée sur la sélection
    private var currentDate: Date {
        let components = DateComponents(year: selectedYear, month: selectedMonth, day: 1)
        return Calendar.current.date(from: components) ?? Date()
    }

    private var exportConfigurationSignature: String {
        [
            type.id,
            format == .pdf ? 0 : 1,
            selectedYear,
            selectedMonth,
            includeCharts ? 1 : 0,
            useDecimalHoursForExport ? 1 : 0,
            userCompany.hashValue
        ]
        .map(String.init)
        .joined(separator: ":")
    }
    
    /// Choix du format des heures, avec l'exemple 8 h 30 écrit comme dans le fichier
    /// choisi : le PDF suit la langue et la région du rapport (« 8h 30m », « 8,50 h »),
    /// le CSV garde son format fixe (« 8h30 », « 8.50 », voir CSVService).
    static func hourFormatLabel(decimal: Bool, format: ExportFormat) -> String {
        let hours = 8.5
        let example: String
        if format == .pdf {
            example = PDFService.shared.formatHours(hours, useDecimal: decimal)
        } else if decimal {
            example = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), hours)
        } else {
            example = HoursFormatter.hoursMinutesText(
                totalMinutes: HoursFormatter.roundedMinutes(hours: hours),
                pattern: HoursFormatter.defaultHoursMinutesPattern
            )
        }
        let key = decimal ? "export.hourFormat.decimal" : "export.hourFormat.standard"
        return key.localized(example)
    }

    // ✅ Bornes de la période sélectionnée (le fetch se fait dans ExportDataActor,
    // hors du main thread).
    private func periodRange() -> (start: Date, end: Date)? {
        let calendar = Calendar.current

        if type == .monthly {
            guard let startOfMonth = calendar.date(from: DateComponents(year: selectedYear, month: selectedMonth)),
                  let startOfNextMonth = calendar.date(byAdding: .month, value: 1, to: startOfMonth) else {
                return nil
            }
            return (startOfMonth, startOfNextMonth)
        } else { // Annual
            guard let startOfYear = calendar.date(from: DateComponents(year: selectedYear)),
                  let startOfNextYear = calendar.date(byAdding: .year, value: 1, to: startOfYear) else {
                return nil
            }
            return (startOfYear, startOfNextYear)
        }
    }
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Options section
                Form {
                    // Format et période
                    Section(header: Text("export.section.options".localized)) {
                        // Choix du format des heures pour l'export
                        Picker("export.hourFormat.label".localized, selection: $useDecimalHoursForExport) {
                            Text(Self.hourFormatLabel(decimal: false, format: format)).tag(false)
                            Text(Self.hourFormatLabel(decimal: true, format: format)).tag(true)
                        }
                        
                        if format == .pdf {
                            Toggle("export.includeCharts".localized, isOn: $includeCharts)
                                .disabled(type == .monthly)
                        }
                    }
                    
                    // Période
                    Section(header: Text("export.section.period".localized)) {
                        if type == .annual {
                            Picker("export.year.label".localized, selection: $selectedYear) {
                                ForEach(availableYears, id: \.self) { year in
                                    Text(String(year)).tag(year)
                                }
                            }
                            .pickerStyle(.wheel)
                        } else {
                            // Year picker
                            Picker("export.year.label".localized, selection: $selectedYear) {
                                ForEach(availableYears, id: \.self) { year in
                                    Text(String(year)).tag(year)
                                }
                            }
                            
                            // Month picker
                            Picker("export.month.label".localized, selection: $selectedMonth) {
                                ForEach(1...12, id: \.self) { month in
                                    Text(monthName(month)).tag(month)
                                }
                            }
                        }
                    }
                    
                    // Entreprise
                    Section(header: Text("export.section.info".localized)) {
                        TextField("export.company.placeholder".localized, text: $userCompany)
                            .focused($focusedField, equals: .company)
                            .submitLabel(.done)
                            .onSubmit {
                                focusedField = nil
                            }
                    }
                    
                    // Génération : bouton système (Liquid Glass), états pressé et
                    // désactivé gérés par le style.
                    Section {
                        Button {
                            focusedField = nil
                            Haptic.impact(.medium)
                            generateDocument()
                        } label: {
                            HStack(spacing: DS.Spacing.md) {
                                if isGenerating {
                                    ProgressView()
                                } else {
                                    Image(systemName: generatedDocumentData == nil ? "doc.badge.plus" : "arrow.clockwise")
                                }
                                Text(generatedDocumentData == nil ? "export.generate.button".localized : "export.regenerate.button".localized)
                            }
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                        .tint(.green)
                        .disabled(isGenerating)
                        .accessibilityIdentifier("export.generate")
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                
                // Aperçu du PDF
                if let pdfData = generatedDocumentData, format == .pdf {
                    Divider()
                    
                    PDFKitView(data: pdfData)
                        .accessibilityIdentifier("export.preview")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding()
                }
                
                // Message si format CSV
                if format == .csv && generatedDocumentData != nil {
                    Divider()
                    
                    VStack(spacing: 24) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 28)
                                .fill(
                                    LinearGradient(
                                        colors: [.green.opacity(0.15), .green.opacity(0.05)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 100, height: 100)

                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 42))
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [.green, .mint],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .accessibilityHidden(true)
                        }

                        VStack(spacing: 8) {
                        Text("export.csv.generated.title".localized)
                                .font(.title2)
                                .fontWeight(.bold)

                        Text("export.csv.generated.help".localized)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                                .padding(.horizontal, 40)
                        }
                        
                        if let shareURL {
                            ShareLink(item: shareURL) {
                                Label("export.share.button".localized, systemImage: "square.and.arrow.up")
                                    .fontWeight(.semibold)
                                    .padding(.horizontal, DS.Spacing.lg)
                            }
                            .buttonStyle(.glassProminent)
                            .controlSize(.large)
                            .tint(.green)
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(type == .monthly ? "export.monthly.title".localized : "export.annual.title".localized)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("action.cancel".localized) {
                        focusedField = nil
                        dismiss()
                    }
                }
                
                if let shareURL {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: shareURL) {
                            Label("export.share.button".localized, systemImage: "square.and.arrow.up")
                        }
                    }
                }

                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("action.done".localized) {
                        focusedField = nil
                    }
                }
            }
            .onAppear(perform: openOnUsefulMonth)
            .onDisappear {
                resetGeneratedDocument()
            }
            .onChange(of: exportConfigurationSignature) { _, _ in
                resetGeneratedDocument()
            }
            .alert("error.title".localized, isPresented: $showingErrorAlert) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(errorMessage ?? "error.generic".localized)
            }
        }
    }

    private var availableYears: [Int] {
        let currentYear = Calendar.current.component(.year, from: Date())
        return Array((currentYear - 5)...currentYear)
    }
    
    /// Export mensuel resté sur le mois en cours : jusqu'au 10, on s'ouvre sur
    /// le mois précédent, en général celui qu'on envoie. Un mois choisi à la
    /// main lors d'une ouverture précédente est gardé.
    private func openOnUsefulMonth() {
        guard type == .monthly else { return }
        let calendar = Calendar.current
        let now = Date()
        guard selectedYear == calendar.component(.year, from: now),
              selectedMonth == calendar.component(.month, from: now) else { return }
        let date = Timesheet.openingDate(for: .month, now: now, currentPeriodIsEmpty: false, calendar: calendar)
        selectedYear = calendar.component(.year, from: date)
        selectedMonth = calendar.component(.month, from: date)
    }

    // Générer document (PDF ou CSV)
    // ✅ Fetch + rendu délégués à ExportDataActor (arrière-plan) : l'UI ne gèle
    // plus pendant la génération d'un rapport annuel avec graphiques.
    private func generateDocument() {
        isGenerating = true

        let exporter = ExportDataActor(modelContainer: modelContext.container)
        let exportDate = currentDate
        let isAnnual = type == .annual
        let company = userCompany
        let charts = includeCharts
        let decimalHours = useDecimalHoursForExport
        // Réglages copiés ici, sur le fil principal : l'acteur ne lit pas
        // UserSettings, qu'iCloud peut modifier pendant le rendu.
        let vacationSettings = VacationSettingsSnapshot.current()

        Task {
            // Générer PDF
            if format == .pdf {
                if let data = await exporter.generatePDFReport(
                    for: exportDate,
                    annual: isAnnual,
                    companyName: company,
                    includeCharts: charts,
                    useDecimalHours: decimalHours,
                    vacationSettings: vacationSettings
                ) {
                    finishGeneratedDocument(data)
                } else {
                    await showError("export.error.pdf".localized)
                }
            } else {
                // Générer CSV
                if let range = periodRange(),
                   let csvData = await exporter.generateCSVExport(
                    start: range.start,
                    end: range.end,
                    useDecimalHours: decimalHours
                   ) {
                    finishGeneratedDocument(csvData)
                } else {
                    await showError("export.error.csv".localized)
                }
            }
        }
    }
    
    // Afficher message d'erreur
    private func showError(_ message: String) async {
        await MainActor.run {
            errorMessage = message
            showingErrorAlert = true
            isGenerating = false
        }
    }
    
    // Obtenir le nom du mois à partir du numéro
    private func monthName(_ month: Int) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = .autoupdatingCurrent
        return dateFormatter.monthSymbols[month - 1].capitalized
    }
    
    private func exportFileName() -> String {
        let year = selectedYear
        let fileExtension = format == .csv ? "csv" : "pdf"
        if type == .monthly {
            let m = String(format: "%02d", selectedMonth)
            return "WorkTimer-\(year)-\(m).\(fileExtension)"
        } else {
            return "WorkTimer-\(year).\(fileExtension)"
        }
    }

    private func finishGeneratedDocument(_ data: Data) {
        generatedDocumentData = data
        shareURL = writeGeneratedDocument(data)
        isGenerating = false
    }

    private func resetGeneratedDocument() {
        generatedDocumentData = nil
        shareURL = nil
    }

    private func writeGeneratedDocument(_ data: Data) -> URL? {
        let fileName = exportFileName()
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try data.write(to: tempURL)
            return tempURL
        } catch {
            AppLogger.error("Failed to write PDF to temp file", category: AppLogger.general, error: error)
            ErrorManager.shared.handleExportError(error.localizedDescription)
            return nil
        }
    }
}

// Vue pour afficher le PDF
struct PDFKitView: UIViewRepresentable {
    let data: Data

    final class Coordinator {
        var loadedData: Data?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }
    
    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displayMode = .singlePage
        pdfView.displayDirection = .vertical
        
        if let document = PDFDocument(data: data) {
            pdfView.document = document
            context.coordinator.loadedData = data
        }
        
        return pdfView
    }
    
    func updateUIView(_ uiView: PDFView, context: Context) {
        guard context.coordinator.loadedData != data else { return }

        if let document = PDFDocument(data: data) {
            uiView.document = document
            context.coordinator.loadedData = data
        }
    }
}

// MARK: - Acteur d'export en arrière-plan

/// ✅ Fetch et rendu PDF/CSV hors du MainActor.
/// @ModelActor fournit un ModelContext dédié sur un executor d'arrière-plan :
/// les WorkDay ne traversent jamais de frontière d'acteur (fetch et rendu
/// dans le même contexte), et UIGraphicsPDFRenderer est utilisable hors main.
@ModelActor
actor ExportDataActor {

    func generatePDFReport(
        for date: Date,
        annual: Bool,
        companyName: String,
        includeCharts: Bool,
        useDecimalHours: Bool,
        vacationSettings: VacationSettingsSnapshot
    ) -> Data? {
        let calendar = Calendar.current
        guard let period = calendar.dateInterval(of: annual ? .year : .month, for: date) else { return nil }
        let start = period.start, end = period.end

        // Journées de la période exportée seulement.
        let descriptor = FetchDescriptor<WorkDay>(
            predicate: #Predicate<WorkDay> {
                $0.date >= start && $0.date < end && !$0.isDeleted
            },
            sortBy: [SortDescriptor(\.date)]
        )
        guard let workDays = try? modelContext.fetch(descriptor) else { return nil }

        // Report des congés : seulement les congés, depuis l'année de début
        // jusqu'à la fin de l'année exportée, sans notes ni horaires.
        let year = calendar.component(.year, from: date)
        let historyStart = calendar.date(from: DateComponents(year: min(vacationSettings.startYear, year))) ?? .distantPast
        let historyEnd = calendar.date(from: DateComponents(year: year + 1)) ?? .distantFuture
        let vacation = WorkDayType.vacation.rawValue
        let halfDayVacation = WorkDayType.halfDayVacation.rawValue
        var vacationDescriptor = FetchDescriptor<WorkDay>(
            predicate: #Predicate<WorkDay> { day in
                day.date >= historyStart &&
                day.date < historyEnd &&
                !day.isDeleted &&
                (day.typeRawValue == vacation || day.typeRawValue == halfDayVacation)
            }
        )
        vacationDescriptor.propertiesToFetch = [\.date, \.typeRawValue, \.isDeleted]
        guard let vacationHistory = try? modelContext.fetch(vacationDescriptor) else { return nil }

        // Initialiseur membre à membre : aucun réglage par défaut lu dans UserSettings.
        let theme = PDFService.PDFTheme(
            companyName: companyName,
            includeSummaryCharts: includeCharts,
            useDecimalHours: useDecimalHours,
            vacationSettings: vacationSettings
        )

        return PDFService.shared.generateReport(
            for: date,
            workDays: workDays,
            annual: annual,
            theme: theme,
            vacationHistory: vacationHistory
        )
    }

    func generateCSVExport(start: Date, end: Date, useDecimalHours: Bool) -> Data? {
        let descriptor = FetchDescriptor<WorkDay>(
            predicate: #Predicate<WorkDay> {
                $0.date >= start && $0.date < end && !$0.isDeleted
            },
            sortBy: [SortDescriptor(\.date)]
        )
        guard let workDays = try? modelContext.fetch(descriptor) else { return nil }

        let csvString = CSVService.shared.generateDetailedExport(
            workDays: workDays,
            useDecimalHours: useDecimalHours
        )
        return CSVService.shared.csvData(content: csvString)
    }
}
