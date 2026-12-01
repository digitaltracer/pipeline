import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

struct OfferComparisonWorkspaceView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \JobApplication.updatedAt, order: .reverse) private var applications: [JobApplication]
    @Query(sort: \OfferComparisonWorksheet.updatedAt, order: .reverse) private var worksheets: [OfferComparisonWorksheet]

    @Bindable var settingsViewModel: SettingsViewModel

    @State private var isLoadingWorksheet = false
    @State private var isGeneratingAI = false
    @State private var errorMessage: String?
    @State private var showingAddFactorAlert = false
    @State private var customFactorTitle = ""
#if os(macOS)
    @State private var isExportingPDF = false
    @State private var showingPDFExporter = false
    @State private var pdfDocument = ResumePDFFileDocument(data: Data())
#endif

    private let worksheetService = OfferComparisonWorksheetService()
    private let scoringService = OfferComparisonScoringService()

    private var offeredApplications: [JobApplication] {
        applications.filter { $0.status == .offered }
    }

    private var worksheet: OfferComparisonWorksheet? {
        worksheets.first
    }

    private var offeredSignature: String {
        offeredApplications.map { "\($0.id.uuidString)-\($0.updatedAt.timeIntervalSinceReferenceDate)" }
            .joined(separator: "|")
    }

    private var aiProvider: AIProvider {
        settingsViewModel.selectedAIProvider
    }

    private var aiModel: String {
        settingsViewModel.preferredModel(for: aiProvider)
    }

    private var aiReady: Bool {
        #if DEBUG
        // The tour runs without an API key; it still shows the worksheet so the screen can be checked.
        if UITestSupport.usesIsolatedStore { return true }
        #endif
        guard !aiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard AICompletionClient.supportsWebSearch(provider: aiProvider, model: aiModel) else { return false }
        return (try? settingsViewModel.apiKeys(for: aiProvider).isEmpty == false) ?? false
    }

    private var knownApplications: [JobApplication] {
        guard let worksheet else { return offeredApplications }
        let applicationsByID = Dictionary(uniqueKeysWithValues: applications.map { ($0.id, $0) })
        return worksheet.knownApplicationIDs.compactMap { applicationsByID[$0] }
    }

    private var selectedApplications: [JobApplication] {
        guard let worksheet else { return [] }
        return scoringService.selectedApplications(for: worksheet, from: applications)
    }

    private var evaluation: OfferComparisonEvaluation? {
        guard let worksheet else { return nil }
        return scoringService.evaluate(worksheet: worksheet, applications: applications)
    }

    var body: some View {
        content
            .task(id: offeredSignature) {
                await loadWorksheetIfNeeded()
            }
            .alert("Compare offers", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "Something went wrong.")
            }
            .alert("Add a factor", isPresented: $showingAddFactorAlert) {
                TextField("Factor name", text: $customFactorTitle)
                Button("Cancel", role: .cancel) { customFactorTitle = "" }
                Button("Add") { addCustomFactor() }
            } message: {
                Text("For example commute, visa sponsorship or learning.")
            }
            #if os(macOS)
            .fileExporter(
                isPresented: $showingPDFExporter,
                document: pdfDocument,
                contentType: .pdf,
                defaultFilename: "Offer Comparison"
            ) { result in
                if case .failure(let error) = result {
                    errorMessage = error.localizedDescription
                }
            }
            #endif
    }

    @ViewBuilder
    private var content: some View {
        #if os(macOS)
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    macHeader
                    mainContent
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let worksheet, offeredApplications.count >= 2, aiReady {
                Rectangle().fill(DS.Colors.line).frame(width: 1)
                ScrollView {
                    OfferAIPanel(worksheet: worksheet, isGenerating: isGeneratingAI)
                        .padding(24)
                }
                .frame(width: 330)
            }
        }
        .background(DS.Colors.surface)
        #else
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                phoneHeader
                mainContent
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, DS.Spacing.sm)
            .padding(.bottom, DS.Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(DS.Colors.ground.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        #endif
    }

    @ViewBuilder
    private var mainContent: some View {
        if offeredApplications.count < 2 {
            OfferEmptyState(title: "Needs two offers", message: offeredApplications.count == 1
                ? "You have one offer. Move a second application to Offered to compare them."
                : "Move two or more applications to Offered to compare them side by side.")
        } else if !aiReady {
            OfferEmptyState(title: "Set up an AI provider", message: "Compare offers needs a provider and model with web search, and an API key, in Settings.")
        } else if isLoadingWorksheet && worksheet == nil {
            ProgressView("Loading the worksheet…").frame(maxWidth: .infinity).padding(.top, 40)
        } else if let worksheet {
            includedChips(worksheet)
            OfferRecommendation(evaluation: evaluation, offerCount: selectedApplications.count)
            #if os(macOS)
            macWorksheet(worksheet)
            #else
            phoneWorksheet(worksheet)
            addFactorButton
            SettingsFootnote("For example commute, visa sponsorship or learning. Factors you add can be renamed and deleted.")
            Hairline()
            OfferAIPanel(worksheet: worksheet, isGenerating: isGeneratingAI)
            refreshButton.frame(maxWidth: .infinity)
            Text("Run it again after you change a weight or a score. PDF export is on the Mac.")
                .typography(.caption)
                .foregroundStyle(DS.Colors.ink3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            #endif
        }
    }

    private var countsLine: String {
        guard let evaluation else { return "" }
        let offers = selectedApplications.count == 1 ? "1 offer" : "\(selectedApplications.count) offers"
        let factors = evaluation.activeFactorCount == 1 ? "1 factor" : "\(evaluation.activeFactorCount) factors"
        let missing = evaluation.missingScoreCount == 0 ? "no scores missing"
            : (evaluation.missingScoreCount == 1 ? "1 score missing" : "\(evaluation.missingScoreCount) scores missing")
        return "\(offers) · \(factors) · \(missing)"
    }

    #if os(iOS)
    private var phoneHeader: some View {
        VStack(alignment: .leading, spacing: 18) {
            IconButton(icon: .back, label: "Back") { dismiss() }
            VStack(alignment: .leading, spacing: 2) {
                if !countsLine.isEmpty {
                    Text(countsLine).typography(.caption).foregroundStyle(DS.Colors.ink3)
                }
                Text("Compare offers").typography(.title).foregroundStyle(DS.Colors.ink).accessibilityAddTraits(.isHeader)
            }
        }
    }
    #endif

    #if os(macOS)
    private var macHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Compare offers").typography(.title).foregroundStyle(DS.Colors.ink).accessibilityAddTraits(.isHeader)
            Spacer()
            addFactorButton
            Button(isExportingPDF ? "Exporting…" : "Export PDF", action: exportPDF)
                .buttonStyle(.quiet)
                .controlSize(.small)
                .disabled(worksheet == nil || selectedApplications.isEmpty || isExportingPDF)
            refreshButton
        }
    }
    #endif

    private var addFactorButton: some View {
        Button { showingAddFactorAlert = true } label: {
            HStack(spacing: 6) {
                Icon(.add, size: 14)
                Text(DS.dense("Add a factor", mac: "Add factor"))
            }
        }
        .buttonStyle(.quiet)
        .controlSize(.small)
        .disabled(worksheet == nil)
    }

    private var refreshButton: some View {
        Button { Task { await runAIAnalysis() } } label: {
            HStack(spacing: 6) {
                if isGeneratingAI { ProgressView().controlSize(.small) } else { Icon(DS.dense(.refresh, mac: .ai), size: 14) }
                Text(isGeneratingAI ? "Analysing…" : "Refresh AI analysis")
            }
            .frame(maxWidth: DS.dense(CGFloat?.some(.infinity), mac: nil))
        }
        .buttonStyle(DS.dense(PipelineButtonStyle.quiet, mac: PipelineButtonStyle.ink))
        .controlSize(DS.dense(ControlSize.large, mac: .small))
        .disabled(worksheet == nil || isGeneratingAI || !aiReady)
    }

    private func includedChips(_ worksheet: OfferComparisonWorksheet) -> some View {
        HStack(alignment: .center, spacing: DS.Spacing.sm) {
            Text(DS.dense("Included", mac: "Comparing")).typography(.caption).foregroundStyle(DS.Colors.ink2)
            WrappingHStack(spacing: DS.Spacing.sm) {
                ForEach(knownApplications) { application in
                    let binding = selectionBinding(for: application, worksheet: worksheet)
                    Button { binding.wrappedValue.toggle() } label: {
                        HStack(spacing: 6) {
                            if binding.wrappedValue { Icon(.check, size: 12) }
                            Text(application.companyName)
                            #if os(macOS)
                            Text(application.role).fontWeight(.regular).opacity(0.75)
                            #endif
                        }
                    }
                    .buttonStyle(ChipButtonStyle(isOn: binding.wrappedValue))
                    .accessibilityAddTraits(binding.wrappedValue ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            #if os(macOS)
            Text(countsLine).typography(.caption).foregroundStyle(DS.Colors.ink2).fixedSize()
            #endif
        }
    }

    private func cells(_ factor: OfferComparisonFactor) -> [OfferCellModel] {
        selectedApplications.map { application in
            switch factor.kind {
            case .baseSalary, .equity4Year, .signingBonus, .totalCompYear1:
                OfferCellModel(application: application, text: scoringService.displayValue(for: factor, application: application).text,
                               field: nil, score: factorScoreBinding(factor, application: application))
            case .pto:
                OfferCellModel(application: application, text: nil, field: offerPTOTextBinding(for: application), score: offerPTOScoreBinding(for: application))
            case .remotePolicy:
                OfferCellModel(application: application, text: nil, field: offerRemotePolicyTextBinding(for: application), score: offerRemotePolicyScoreBinding(for: application))
            case .growthScore:
                OfferCellModel(application: application, text: OfferCellModel.outOfFive(application.offerGrowthScore),
                               field: nil, score: offerGrowthScoreBinding(for: application))
            case .teamCultureFit:
                OfferCellModel(application: application, text: OfferCellModel.outOfFive(application.offerTeamCultureFitScore),
                               field: nil, score: offerTeamCultureFitBinding(for: application))
            case .custom:
                OfferCellModel(application: application, text: nil, field: customValueTextBinding(factor: factor, application: application),
                               score: factorScoreBinding(factor, application: application))
            }
        }
    }

    /// The built-in factors under their sentence-case names; custom factors keep what the user typed.
    private static func displayTitle(_ factor: OfferComparisonFactor) -> String {
        switch factor.kind {
        case .baseSalary: "Base salary"
        case .equity4Year: "Equity, 4 year estimate"
        case .signingBonus: "Signing bonus"
        case .totalCompYear1: "Total comp, year 1"
        case .pto: "PTO"
        case .remotePolicy: "Remote policy"
        case .growthScore: "Growth"
        case .teamCultureFit: "Team and culture fit"
        case .custom: factor.title
        }
    }

    private func factorTitle(_ factor: OfferComparisonFactor) -> OfferFactorTitle {
        OfferFactorTitle(
            title: Self.displayTitle(factor),
            customTitle: factor.kind == .custom ? factorTitleBinding(factor) : nil,
            weight: factorWeightBinding(factor),
            onDelete: factor.kind == .custom ? { deleteCustomFactor(factor) } : nil
        )
    }

    #if os(iOS)
    private func phoneWorksheet(_ worksheet: OfferComparisonWorksheet) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Worksheet").typography(.headline).foregroundStyle(DS.Colors.ink).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Weight 1 to 10 · score 0 to 5").typography(.caption).foregroundStyle(DS.Colors.ink2)
            }
            .padding(.bottom, DS.Spacing.sm)
            ForEach(worksheet.sortedFactors.filter(\.isEnabled)) { factor in
                OfferFactorBlock(title: factorTitle(factor), cells: cells(factor))
                Hairline()
            }
        }
    }
    #endif

    #if os(macOS)
    private func macWorksheet(_ worksheet: OfferComparisonWorksheet) -> some View {
        VStack(spacing: 0) {
            OfferTableHeader(applications: selectedApplications)
            Hairline()
            ForEach(worksheet.sortedFactors.filter(\.isEnabled)) { factor in
                OfferTableRow(title: factorTitle(factor), cells: cells(factor))
                Hairline()
            }
            Button { showingAddFactorAlert = true } label: {
                HStack(spacing: 8) {
                    Icon(.add, size: 14)
                    Text("Add a factor")
                }
                .typography(.body)
                .foregroundStyle(DS.Colors.ink2)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Rectangle().fill(DS.Colors.line2).frame(height: 1)
            OfferTableTotals(applications: selectedApplications, evaluation: evaluation)
        }
    }
    #endif

    private func loadWorksheetIfNeeded() async {
        guard aiReady, offeredApplications.count >= 2 else { return }
        isLoadingWorksheet = true
        defer { isLoadingWorksheet = false }

        do {
            _ = try worksheetService.loadOrCreateWorksheet(
                in: modelContext,
                offeredApplications: offeredApplications
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runAIAnalysis() async {
        guard aiReady, let worksheet else { return }
        isGeneratingAI = true
        defer { isGeneratingAI = false }

        do {
            let output = try await settingsViewModel.withAPIKeyWaterfall(for: aiProvider) { apiKey in
                try await OfferComparisonAnalysisService.generate(
                    provider: aiProvider,
                    apiKey: apiKey,
                    model: aiModel,
                    worksheet: worksheet,
                    applications: selectedApplications,
                    scoringService: scoringService
                )
            }

            worksheet.setRecommendationOutput(
                text: output.recommendationText,
                provider: aiProvider.rawValue,
                model: aiModel,
                citations: output.recommendationCitations
            )
            worksheet.setNegotiationOutput(
                text: output.negotiationText,
                provider: aiProvider.rawValue,
                model: aiModel,
                citations: output.negotiationCitations
            )
            try modelContext.save()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

#if os(macOS)
    private func exportPDF() {
        guard let worksheet, let evaluation else { return }

        do {
            isExportingPDF = true
            defer { isExportingPDF = false }
            pdfDocument = try OfferComparisonPDFExportService.makeDocument(
                worksheet: worksheet,
                applications: applications,
                evaluation: evaluation,
                scoringService: scoringService
            )
            showingPDFExporter = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }
#endif

    private func addCustomFactor() {
        guard let worksheet else { return }
        let title = customFactorTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }

        do {
            _ = try worksheetService.addCustomFactor(titled: title, to: worksheet, context: modelContext)
            customFactorTitle = ""
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteCustomFactor(_ factor: OfferComparisonFactor) {
        do {
            try worksheetService.deleteCustomFactor(factor, context: modelContext)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveContext() {
        do {
            try modelContext.save()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func selectionBinding(
        for application: JobApplication,
        worksheet: OfferComparisonWorksheet
    ) -> Binding<Bool> {
        Binding<Bool>(
            get: { worksheet.selectedApplicationIDs.contains(application.id) },
            set: { isSelected in
                do {
                    try worksheetService.setSelection(
                        applicationID: application.id,
                        isSelected: isSelected,
                        on: worksheet,
                        context: modelContext
                    )
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        )
    }

    private func factorWeightBinding(_ factor: OfferComparisonFactor) -> Binding<Int> {
        Binding<Int>(
            get: { factor.weight },
            set: { newValue in
                factor.setWeight(newValue)
                saveContext()
            }
        )
    }

    private func factorTitleBinding(_ factor: OfferComparisonFactor) -> Binding<String> {
        Binding<String>(
            get: { factor.title },
            set: { newValue in
                factor.rename(newValue)
                saveContext()
            }
        )
    }

    private func factorScoreBinding(
        _ factor: OfferComparisonFactor,
        application: JobApplication
    ) -> Binding<Int> {
        Binding<Int>(
            get: { scoringService.score(for: factor, application: application) ?? 0 },
            set: { newValue in
                do {
                    try worksheetService.upsertValue(
                        for: factor,
                        applicationID: application.id,
                        displayText: factor.value(for: application.id)?.displayText,
                        score: newValue == 0 ? nil : newValue,
                        context: modelContext
                    )
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        )
    }

    private func customValueTextBinding(
        factor: OfferComparisonFactor,
        application: JobApplication
    ) -> Binding<String> {
        Binding<String>(
            get: { factor.value(for: application.id)?.displayText ?? "" },
            set: { newValue in
                do {
                    try worksheetService.upsertValue(
                        for: factor,
                        applicationID: application.id,
                        displayText: newValue,
                        score: factor.value(for: application.id)?.score,
                        context: modelContext
                    )
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        )
    }

    private func offerPTOTextBinding(for application: JobApplication) -> Binding<String> {
        Binding<String>(
            get: { application.offerPTOText ?? "" },
            set: { newValue in
                application.setOfferPTO(text: newValue, score: application.offerPTOScore)
                saveContext()
            }
        )
    }

    private func offerPTOScoreBinding(for application: JobApplication) -> Binding<Int> {
        Binding<Int>(
            get: { application.offerPTOScore ?? 0 },
            set: { newValue in
                application.setOfferPTO(text: application.offerPTOText, score: newValue == 0 ? nil : newValue)
                saveContext()
            }
        )
    }

    private func offerRemotePolicyTextBinding(for application: JobApplication) -> Binding<String> {
        Binding<String>(
            get: { application.offerRemotePolicyText ?? "" },
            set: { newValue in
                application.setOfferRemotePolicy(text: newValue, score: application.offerRemotePolicyScore)
                saveContext()
            }
        )
    }

    private func offerRemotePolicyScoreBinding(for application: JobApplication) -> Binding<Int> {
        Binding<Int>(
            get: { application.offerRemotePolicyScore ?? 0 },
            set: { newValue in
                application.setOfferRemotePolicy(text: application.offerRemotePolicyText, score: newValue == 0 ? nil : newValue)
                saveContext()
            }
        )
    }

    private func offerGrowthScoreBinding(for application: JobApplication) -> Binding<Int> {
        Binding<Int>(
            get: { application.offerGrowthScore ?? 0 },
            set: { newValue in
                application.setOfferGrowthScore(newValue == 0 ? nil : newValue)
                saveContext()
            }
        )
    }

    private func offerTeamCultureFitBinding(for application: JobApplication) -> Binding<Int> {
        Binding<Int>(
            get: { application.offerTeamCultureFitScore ?? 0 },
            set: { newValue in
                application.setOfferTeamCultureFitScore(newValue == 0 ? nil : newValue)
                saveContext()
            }
        )
    }
}
