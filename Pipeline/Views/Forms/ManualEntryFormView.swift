import SwiftUI
import SwiftData
import PipelineKit

struct ManualEntryFormView: View {
    @Query(sort: \JobSearchCycle.startDate, order: .reverse) private var cycles: [JobSearchCycle]
    @Bindable var viewModel: AddEditApplicationViewModel
    /// Off when the short form above already asks for company, role, location, stage, priority and description.
    var showsBasics = true

    @State private var showingAddCustomStatus = false
    @State private var showingAddCustomSource = false
    @State private var showingAddCustomInterviewStage = false

    @State private var customStatusText: String = ""
    @State private var customSourceText: String = ""
    @State private var customInterviewStageText: String = ""

    private var statusOptions: [ApplicationStatus] {
        let defaults = ApplicationStatus.allCases.sorted { $0.sortOrder < $1.sortOrder }
        let customs = CustomValuesStore.customStatuses()
            .map { ApplicationStatus(rawValue: $0) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        return (defaults + customs).uniquedPreservingOrder(by: { $0.rawValue.lowercased() })
    }

    private var sourceOptions: [Source] {
        let defaults = Source.allCases
        let customs = CustomValuesStore.customSources()
            .map { Source(rawValue: $0) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        return (defaults + customs).uniquedPreservingOrder(by: { $0.rawValue.lowercased() })
    }

    private var interviewStageOptions: [InterviewStage] {
        let defaults = InterviewStage.orderedCases
        let customs = CustomValuesStore.customInterviewStages()
            .map { InterviewStage(rawValue: $0) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        return (defaults + customs).uniquedPreservingOrder(by: { $0.rawValue.lowercased() })
    }

    private var cycleOptions: [JobSearchCycle] {
        cycles.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive {
                return lhs.isActive && !rhs.isActive
            }
            if lhs.startDate != rhs.startDate {
                return lhs.startDate > rhs.startDate
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.dense(20, mac: 18)) {
            jobCard
            standingCard
            payCard
            datesCard
            if showsBasics {
                FormCard("Job description") {
                    FormTextArea(prompt: "Paste or type the job description", text: $viewModel.jobDescription, lines: 5...14)
                }
                ForEach(viewModel.validationErrors, id: \.self) { error in
                    ApplicationStateLine(text: error, tone: .failure)
                }
            }
        }
        .onAppear {
            viewModel.ensureDefaultCycleSelection(from: cycleOptions)
        }
        .customValueAlert("Custom status", prompt: "On hold", text: $customStatusText, isPresented: $showingAddCustomStatus) { value in
            CustomValuesStore.addCustomStatus(value)
            viewModel.status = .custom(value)
        }
        .customValueAlert("Custom source", prompt: "Recruiter", text: $customSourceText, isPresented: $showingAddCustomSource) { value in
            CustomValuesStore.addCustomSource(value)
            viewModel.source = .custom(value)
        }
        .customValueAlert("Custom interview stage", prompt: "Onsite", text: $customInterviewStageText, isPresented: $showingAddCustomInterviewStage) { value in
            CustomValuesStore.addCustomInterviewStage(value)
            viewModel.interviewStage = .custom(value)
        }
    }

    private var jobCard: some View {
        FormCard(showsBasics ? "Job" : nil) {
            if showsBasics {
                FormField(label: "Company", prompt: "Required", text: $viewModel.companyName, kind: .name, identifier: "Company Name *")
                Hairline()
                FormField(label: "Role", prompt: "Required", text: $viewModel.role, kind: .name, identifier: "Role / Position *")
                Hairline()
                FormField(label: "Location", prompt: "Required", text: $viewModel.location, kind: .name, identifier: "Location *")
                Hairline()
            }
            FormField(label: "Job link", prompt: "https://…", text: $viewModel.jobURL, kind: .url, identifier: "Job URL")
                .onChange(of: viewModel.jobURL) { _, _ in
                    viewModel.onJobURLChanged()
                }
            Hairline()
            FormMenu(
                label: "Seniority",
                selection: $viewModel.seniorityOverride,
                options: [(nil, "Auto")] + SeniorityBand.allCases.map { (Optional($0), $0.title) }
            )
            if !cycleOptions.isEmpty {
                Hairline()
                FormMenu(
                    label: "Search cycle",
                    selection: $viewModel.selectedCycleID,
                    options: [(nil, "No cycle")] + cycleOptions.map { (Optional($0.id), cyclePickerTitle(for: $0)) }
                )
            }
        }
    }

    private var standingCard: some View {
        FormCard("Where it stands") {
            if showsBasics {
                FormMenu(label: "Status", selection: $viewModel.status, options: statusOptions.map { ($0, $0.displayName) }) {
                    Divider()
                    Button("Add custom status") { showingAddCustomStatus = true }
                }
                Hairline()
                FormMenu(label: "Priority", selection: $viewModel.priority, options: Priority.allCases.map { ($0, $0.displayName) })
                Hairline()
            }
            FormMenu(
                label: "Interview stage",
                selection: $viewModel.interviewStage,
                options: [(nil, "Not set")] + interviewStageOptions.map { (Optional($0), $0.displayName) }
            ) {
                Divider()
                Button("Add custom interview stage") { showingAddCustomInterviewStage = true }
            }
            Hairline()
            FormMenu(label: "Source", selection: $viewModel.source, options: sourceOptions.map { ($0, $0.displayName) }) {
                Divider()
                Button("Add custom source") { showingAddCustomSource = true }
            }
            Hairline()
            FormMenu(label: "Platform", selection: $viewModel.platform, options: Platform.allCases.map { ($0, $0.displayName) })
        }
    }

    private var payCard: some View {
        FormCard("Pay") {
            FormMenu(label: "Currency", selection: $viewModel.currency, options: Currency.allCases.map { ($0, "\($0.displayName) (\($0.symbol))") })
            Hairline()
            FormRangeField(label: "Posted base", low: $viewModel.salaryMinString, high: $viewModel.salaryMaxString)
            Hairline()
            FormField(label: "Posted bonus", prompt: "Per year", text: $viewModel.postedBonusString, kind: .number)
            Hairline()
            FormField(label: "Posted equity", prompt: "Per year", text: $viewModel.postedEquityString, kind: .number)
            Hairline()
            FormToggle(label: "Track what you expect", isOn: $viewModel.showExpectedCompensation)
            if viewModel.showExpectedCompensation {
                Hairline()
                FormRangeField(label: "Expected base", low: $viewModel.expectedSalaryMinString, high: $viewModel.expectedSalaryMaxString)
                Hairline()
                FormField(label: "Expected bonus", prompt: "Per year", text: $viewModel.expectedBonusString, kind: .number)
                Hairline()
                FormField(label: "Expected equity", prompt: "Per year", text: $viewModel.expectedEquityString, kind: .number)
            }
            Hairline()
            FormToggle(label: "Track the final offer", isOn: $viewModel.showOfferCompensation)
            if viewModel.showOfferCompensation { offerRows }
        }
    }

    @ViewBuilder
    private var offerRows: some View {
        Hairline()
        FormField(label: "Offer base", prompt: "Per year", text: $viewModel.offerBaseString, kind: .number)
        Hairline()
        FormField(label: "Offer bonus", prompt: "Per year", text: $viewModel.offerBonusString, kind: .number)
        Hairline()
        FormField(label: "Equity", prompt: "4 year estimate", text: $viewModel.offerEquityString, kind: .number)
        Hairline()
        FormField(label: "Time off", prompt: "Such as 25 days", text: $viewModel.offerPTOText)
        Hairline()
        FormField(label: "Remote policy", prompt: "Such as 2 days in office", text: $viewModel.offerRemotePolicyText)
        Hairline()
        scoreRow("Time off score", $viewModel.offerPTOScoreString)
        Hairline()
        scoreRow("Remote score", $viewModel.offerRemotePolicyScoreString)
        Hairline()
        scoreRow("Growth score", $viewModel.offerGrowthScoreString)
        Hairline()
        scoreRow("Team score", $viewModel.offerTeamCultureFitScoreString)
    }

    private func scoreRow(_ label: String, _ value: Binding<String>) -> some View {
        FormRow(label) { ScoreSegments(rating: scoreBinding(value), minRating: 0, size: 18) }
    }

    private var datesCard: some View {
        FormCard("Dates") {
            FormRow("Applied") { DateField("Applied on", date: optionalDate(\.appliedDate, isSet: \.hasAppliedDate), kind: .past) }
            Hairline()
            FormRow("Follow up") { DateField("Follow-up reminder", date: optionalDate(\.nextFollowUpDate, isSet: \.hasFollowUpDate)) }
            Hairline()
            FormRow("Posted") { DateField("Posted on", date: optionalDate(\.postedAt, isSet: \.hasPostedAt), kind: .past) }
            Hairline()
            FormRow("Deadline") { DateField("Application deadline", date: optionalDate(\.applicationDeadline, isSet: \.hasApplicationDeadline)) }
            Hairline()
            FormToggle(label: "Add to apply queue", isOn: $viewModel.isInApplyQueue)
                .disabled(viewModel.status != .saved)
        }
    }

    private func cyclePickerTitle(for cycle: JobSearchCycle) -> String {
        if cycle.isActive {
            return "\(cycle.name) (Active)"
        }
        return cycle.name
    }

    /// One optional date from the view model's date and its "is set" flag.
    private func optionalDate(
        _ date: ReferenceWritableKeyPath<AddEditApplicationViewModel, Date?>,
        isSet: ReferenceWritableKeyPath<AddEditApplicationViewModel, Bool>
    ) -> Binding<Date?> {
        Binding(
            get: { viewModel[keyPath: isSet] ? viewModel[keyPath: date] : nil },
            set: { newValue in
                if let newValue { viewModel[keyPath: date] = newValue }
                viewModel[keyPath: isSet] = newValue != nil
            }
        )
    }

    private func scoreBinding(_ stringBinding: Binding<String>) -> Binding<Int> {
        Binding<Int>(
            get: {
                guard let value = Int(stringBinding.wrappedValue), value > 0 else { return 0 }
                return min(max(value, 1), 5)
            },
            set: { stringBinding.wrappedValue = $0 <= 0 ? "" : String(min(max($0, 1), 5)) }
        )
    }

}

private extension Array {
    func uniquedPreservingOrder<T: Hashable>(by key: (Element) -> T) -> [Element] {
        var seen = Set<T>()
        var result: [Element] = []
        result.reserveCapacity(count)
        for element in self {
            let value = key(element)
            guard !seen.contains(value) else { continue }
            seen.insert(value)
            result.append(element)
        }
        return result
    }
}

private extension View {
    /// Asks for a new status, source or stage name.
    func customValueAlert(
        _ title: String,
        prompt: String,
        text: Binding<String>,
        isPresented: Binding<Bool>,
        onAdd: @escaping (String) -> Void
    ) -> some View {
        alert(title, isPresented: isPresented) {
            TextField(prompt, text: text)
            Button("Add") {
                let value = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { onAdd(value) }
                text.wrappedValue = ""
            }
            Button("Cancel", role: .cancel) { text.wrappedValue = "" }
        }
    }
}

#Preview {
    ManualEntryFormView(viewModel: AddEditApplicationViewModel())
}
