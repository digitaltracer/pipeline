import SwiftUI
import SwiftData
import PipelineKit

/// Collects a job posting and a time budget, then runs the gap analysis that starts a prep plan.
struct NewPrepPlanView: View {
    enum Source: String, CaseIterable, Identifiable {
        case url = "Job URL"
        case application = "Application"
        case text = "Paste text"

        var id: String { rawValue }
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \JobApplication.createdAt, order: .reverse) private var applications: [JobApplication]

    let settingsViewModel: SettingsViewModel
    /// Set when the plan is started from an application; the source picker is hidden.
    let fixedApplication: JobApplication?
    let onCreated: (PrepPlan) -> Void

    @State private var source: Source
    @State private var jobURL = ""
    @State private var companyName = ""
    @State private var role = ""
    @State private var jobDescription = ""
    @State private var selectedApplicationID: UUID?
    @State private var targetDate = Calendar.current.date(byAdding: .day, value: 28, to: Date()) ?? Date()
    @State private var hoursPerWeek = 6
    @State private var parser: AIParsingViewModel?
    @State private var viewModel: PrepPlanViewModel?
    @State private var fetchError: String?
    @State private var fetchNeedsLogin = false
    @State private var isFetching = false

    init(
        settingsViewModel: SettingsViewModel,
        fixedApplication: JobApplication? = nil,
        onCreated: @escaping (PrepPlan) -> Void
    ) {
        self.settingsViewModel = settingsViewModel
        self.fixedApplication = fixedApplication
        self.onCreated = onCreated
        _source = State(initialValue: fixedApplication == nil ? .url : .application)
    }

    private var applicationsWithDescription: [JobApplication] {
        applications.filter { !($0.jobDescription ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var linkedApplication: JobApplication? {
        if let fixedApplication { return fixedApplication }
        guard source == .application else { return nil }
        return applications.first { $0.id == selectedApplicationID }
    }

    private var trimmedDescription: String {
        jobDescription.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isAnalyzing: Bool { viewModel?.isAnalyzing == true }

    private var canAnalyze: Bool {
        !trimmedDescription.isEmpty
            && !role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && viewModel?.currentResumeRevision != nil
            && !isAnalyzing
            && !isFetching
    }

    var body: some View {
        FormPage {
            VStack(spacing: DesignSystem.Spacing.ms) {
                if fixedApplication == nil {
                    SegmentedControl(selection: $source, options: Source.allCases.map { ($0, $0.rawValue) })
                }
                FormCard(note: "Gaps are read from the description, so check it first.") {
                    switch source {
                    case .url:
                        urlInput
                        Hairline()
                    case .application:
                        if fixedApplication == nil {
                            applicationPicker
                            Hairline()
                        }
                    case .text:
                        EmptyView()
                    }
                    FormField(label: "Company", prompt: "Where the job is", text: $companyName, kind: .name)
                    Hairline()
                    FormField(label: "Role", prompt: "Required", text: $role, kind: .name)
                    Hairline()
                    FormTextArea(label: "Job description", prompt: "Paste the posting here", text: $jobDescription, lines: 7...14)
                }
            }

            FormCard("Your time") {
                FormRow("Target date") {
                    DateField("Target date", date: $targetDate, minimumDate: Date())
                }
                Hairline()
                FormRow("Hours a week") {
                    SettingsStepper(value: $hoursPerWeek, range: 1...40, label: "Hours a week")
                }
            }

            if viewModel != nil, viewModel?.currentResumeRevision == nil {
                ApplicationStateLine(text: "Add your master resume in Resume first. Gaps are measured against it.", tone: .warning)
            }
            if let error = viewModel?.error {
                ApplicationStateLine(text: error, tone: .failure)
            }
        }
        .sheetFrame(
            "New prep plan",
            detail: "Compare your resume with a job and get a study plan for the gaps.",
            note: isAnalyzing ? "Comparing your resume with the posting. This can take a minute." : nil,
            action: SheetAction(title: isAnalyzing ? "Analyzing" : "Analyze gaps", isEnabled: canAnalyze, isBusy: isAnalyzing) {
                Task { await analyze() }
            }
        )
        .onAppear {
            if viewModel == nil {
                viewModel = PrepPlanViewModel(settingsViewModel: settingsViewModel, modelContext: modelContext)
                parser = AIParsingViewModel(settingsViewModel: settingsViewModel, modelContext: modelContext)
            }
            if let fixedApplication {
                fill(from: fixedApplication)
            }
        }
        .onChange(of: selectedApplicationID) { _, _ in
            if let linkedApplication {
                fill(from: linkedApplication)
            }
        }
    }

    @ViewBuilder
    private var urlInput: some View {
        HStack(spacing: DesignSystem.Spacing.ms) {
            Text("Job link").typography(.footnote).foregroundStyle(DesignSystem.Colors.ink2)
                .frame(width: FormMetrics.labelWidth, alignment: .leading)
            FormTextInput(label: "Job link", prompt: "https://…", text: $jobURL, kind: .url)
            Button {
                Task { await fetchPosting() }
            } label: {
                if isFetching {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Fetch")
                }
            }
            .buttonStyle(.quiet)
            .controlSize(.small)
            .fixedSize()
            .disabled(jobURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isFetching || isAnalyzing)
        }
        .formRowFrame()

        if let fetchError {
            VStack(alignment: .leading, spacing: 4) {
                ApplicationStateLine(text: fetchError, tone: .failure)
                if fetchNeedsLogin {
                    Text("Pages behind a login, such as many LinkedIn postings, cannot be fetched here. Copy the job text from your browser and paste it below.")
                        .typography(.caption)
                        .foregroundStyle(DesignSystem.Colors.ink3)
                }
            }
            .formRowFrame()
        }
    }

    private var applicationPicker: some View {
        FormMenu(
            label: "Application",
            selection: $selectedApplicationID,
            options: [(nil, "Choose")] + applicationsWithDescription.map { (Optional($0.id), "\($0.role) at \($0.companyName)") }
        )
    }

    private func fill(from application: JobApplication) {
        companyName = application.companyName
        role = application.role
        jobDescription = application.jobDescription ?? ""
        jobURL = application.jobURL ?? ""
    }

    @MainActor
    private func fetchPosting() async {
        guard let parser else { return }
        isFetching = true
        fetchError = nil
        fetchNeedsLogin = false
        defer { isFetching = false }

        // One posting per plan; extra lines would start a batch parse.
        let firstLine = jobURL
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        parser.jobURL = firstLine
        await parser.parseJobURL()

        if let parsed = parser.parsedData {
            if !parsed.companyName.isEmpty { companyName = parsed.companyName }
            if !parsed.role.isEmpty { role = parsed.role }
            if !parsed.jobDescription.isEmpty { jobDescription = parsed.jobDescription }
            if parsed.jobDescription.isEmpty {
                fetchError = "The page loaded but no job description was found."
                fetchNeedsLogin = true
            }
        } else {
            fetchError = parser.error ?? "Could not fetch that page."
            fetchNeedsLogin = parser.browserHandoffURL != nil
        }
    }

    @MainActor
    private func analyze() async {
        guard let viewModel else { return }
        let trimmedURL = jobURL.trimmingCharacters(in: .whitespacesAndNewlines)

        let plan = await viewModel.createPlan(
            companyName: companyName,
            role: role,
            jobURL: trimmedURL.isEmpty ? nil : trimmedURL,
            jobDescription: trimmedDescription,
            targetDate: targetDate,
            hoursPerWeek: hoursPerWeek,
            application: linkedApplication
        )

        if let plan {
            onCreated(plan)
        }
    }
}
