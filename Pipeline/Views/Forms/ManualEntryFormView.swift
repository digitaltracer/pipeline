import SwiftUI
import SwiftData
import PipelineKit

struct ManualEntryFormView: View {
    @Query(sort: \JobSearchCycle.startDate, order: .reverse) private var cycles: [JobSearchCycle]
    @Bindable var viewModel: AddEditApplicationViewModel
    @Environment(\.colorScheme) private var colorScheme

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
        #if os(macOS)
        VStack(alignment: .leading, spacing: 18) {
            LabeledTextField(
                label: "Job URL",
                placeholder: "https://linkedin.com/jobs/...",
                text: $viewModel.jobURL
            )
            .onChange(of: viewModel.jobURL) { _, _ in
                viewModel.onJobURLChanged()
            }

            HStack(spacing: 16) {
                LabeledTextField(label: "Company *", placeholder: "Apple", text: $viewModel.companyName)
                LabeledTextField(label: "Role *", placeholder: "Senior Software Engineer", text: $viewModel.role)
            }

            LabeledTextField(label: "Location *", placeholder: "San Francisco, CA (Remote)", text: $viewModel.location)

            VStack(alignment: .leading, spacing: 10) {
                Text("Seniority")
                    .typography(.body)
                    .foregroundColor(DesignSystem.Colors.ink2)

                Picker("Seniority", selection: $viewModel.seniorityOverride) {
                    Text("Auto").tag(nil as SeniorityBand?)
                    ForEach(SeniorityBand.allCases) { band in
                        Text(band.title).tag(band as SeniorityBand?)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .appInput()
            }

            if !cycleOptions.isEmpty {
                LabeledOptionalPicker(label: "Search cycle", selection: $viewModel.selectedCycleID) {
                    Text("No cycle").tag(nil as UUID?)
                    ForEach(cycleOptions) { cycle in
                        Text(cyclePickerTitle(for: cycle)).tag(cycle.id as UUID?)
                    }
                }
            }

            LazyVGrid(columns: [
                GridItem(.flexible()),
                GridItem(.flexible()),
                GridItem(.flexible())
            ], spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Status")
                        .typography(.body)
                        .foregroundColor(DesignSystem.Colors.ink2)

                    HStack(spacing: 8) {
                        Picker("", selection: $viewModel.status) {
                            ForEach(statusOptions) { status in
                                Text(status.displayName).tag(status)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .appInput()
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Button {
                            showingAddCustomStatus = true
                        } label: {
                            Icon(.add, size: 13)
                                .foregroundColor(DesignSystem.Colors.ink)
                                .frame(width: 36, height: 36)
                                .background(
                                    RoundedRectangle(cornerRadius: DesignSystem.Radius.control, style: .continuous)
                                        .fill(DesignSystem.Colors.inset)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: DesignSystem.Radius.control, style: .continuous)
                                        .stroke(DesignSystem.Colors.line, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .fastTooltip("Add custom status")
                        .popover(isPresented: $showingAddCustomStatus, arrowEdge: .top) {
                            AddCustomValuePopover(
                                title: "Add custom status",
                                placeholder: "On Hold",
                                text: $customStatusText,
                                onCancel: { showingAddCustomStatus = false },
                                onAdd: {
                                    CustomValuesStore.addCustomStatus(customStatusText)
                                    let value = customStatusText.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !value.isEmpty {
                                        viewModel.status = .custom(value)
                                    }
                                    customStatusText = ""
                                    showingAddCustomStatus = false
                                }
                            )
                        }
                    }
                }

                LabeledPicker(label: "Priority", selection: $viewModel.priority) {
                    ForEach(Priority.allCases) { priority in
                        Text(priority.displayName).tag(priority)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Source")
                        .typography(.body)
                        .foregroundColor(DesignSystem.Colors.ink2)

                    HStack(spacing: 8) {
                        Picker("", selection: $viewModel.source) {
                            ForEach(sourceOptions) { source in
                                Text(source.displayName).tag(source)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .appInput()
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Button {
                            showingAddCustomSource = true
                        } label: {
                            Icon(.add, size: 13)
                                .foregroundColor(DesignSystem.Colors.ink)
                                .frame(width: 36, height: 36)
                                .background(
                                    RoundedRectangle(cornerRadius: DesignSystem.Radius.control, style: .continuous)
                                        .fill(DesignSystem.Colors.inset)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: DesignSystem.Radius.control, style: .continuous)
                                        .stroke(DesignSystem.Colors.line, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .fastTooltip("Add custom source")
                        .popover(isPresented: $showingAddCustomSource, arrowEdge: .top) {
                            AddCustomValuePopover(
                                title: "Add custom source",
                                placeholder: "Recruiter",
                                text: $customSourceText,
                                onCancel: { showingAddCustomSource = false },
                                onAdd: {
                                    CustomValuesStore.addCustomSource(customSourceText)
                                    let value = customSourceText.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !value.isEmpty {
                                        viewModel.source = .custom(value)
                                    }
                                    customSourceText = ""
                                    showingAddCustomSource = false
                                }
                            )
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Posted compensation")
                    .typography(.body)
                    .foregroundColor(DesignSystem.Colors.ink2)

                HStack(spacing: 10) {
                    Picker("", selection: $viewModel.currency) {
                        ForEach(Currency.allCases) { currency in
                            Text(currency.displayName).tag(currency)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 80)
                    .appInput()

                    TextField("Base min", text: $viewModel.salaryMinString)
                        .textFieldStyle(.plain)
                        .appInput()

                    Text("to")
                        .typography(.body)
                        .foregroundColor(DesignSystem.Colors.ink2)

                    TextField("Base max", text: $viewModel.salaryMaxString)
                        .textFieldStyle(.plain)
                        .appInput()
                }

                HStack(spacing: 10) {
                    TextField("Annual bonus", text: $viewModel.postedBonusString)
                        .textFieldStyle(.plain)
                        .appInput()

                    TextField("Annual equity", text: $viewModel.postedEquityString)
                        .textFieldStyle(.plain)
                        .appInput()
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Toggle("Track expected compensation", isOn: $viewModel.showExpectedCompensation)
                    .toggleStyle(.inkSwitch)

                if viewModel.showExpectedCompensation {
                    HStack(spacing: 10) {
                        TextField("Expected base min", text: $viewModel.expectedSalaryMinString)
                            .textFieldStyle(.plain)
                            .appInput()

                        Text("to")
                            .typography(.body)
                            .foregroundColor(DesignSystem.Colors.ink2)

                        TextField("Expected base max", text: $viewModel.expectedSalaryMaxString)
                            .textFieldStyle(.plain)
                            .appInput()
                    }

                    HStack(spacing: 10) {
                        TextField("Expected bonus", text: $viewModel.expectedBonusString)
                            .textFieldStyle(.plain)
                            .appInput()

                        TextField("Expected equity", text: $viewModel.expectedEquityString)
                            .textFieldStyle(.plain)
                            .appInput()
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Toggle("Track final offer compensation", isOn: $viewModel.showOfferCompensation)
                    .toggleStyle(.inkSwitch)

                if viewModel.showOfferCompensation {
                    HStack(spacing: 10) {
                        TextField("Offer base", text: $viewModel.offerBaseString)
                            .textFieldStyle(.plain)
                            .appInput()

                        TextField("Offer bonus", text: $viewModel.offerBonusString)
                            .textFieldStyle(.plain)
                            .appInput()

                        TextField("Equity (4yr est.)", text: $viewModel.offerEquityString)
                            .textFieldStyle(.plain)
                            .appInput()
                    }

                    HStack(spacing: 10) {
                        TextField("PTO", text: $viewModel.offerPTOText)
                            .textFieldStyle(.plain)
                            .appInput()

                        scoreField(label: "PTO score", rating: scoreBinding($viewModel.offerPTOScoreString))

                        TextField("Remote policy", text: $viewModel.offerRemotePolicyText)
                            .textFieldStyle(.plain)
                            .appInput()

                        scoreField(label: "Remote score", rating: scoreBinding($viewModel.offerRemotePolicyScoreString))
                    }

                    HStack(spacing: 18) {
                        qualitativeScoreRow(
                            title: "Growth",
                            rating: scoreBinding($viewModel.offerGrowthScoreString)
                        )

                        qualitativeScoreRow(
                            title: "Team/Culture",
                            rating: scoreBinding($viewModel.offerTeamCultureFitScoreString)
                        )
                    }
                }
            }

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Interview stage")
                        .typography(.body)
                        .foregroundColor(DesignSystem.Colors.ink2)

                    HStack(spacing: 8) {
                        Picker("", selection: $viewModel.interviewStage) {
                            Text("Not set").tag(nil as InterviewStage?)
                            ForEach(interviewStageOptions) { stage in
                                Text(stage.displayName).tag(stage as InterviewStage?)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .appInput()
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Button {
                            showingAddCustomInterviewStage = true
                        } label: {
                            Icon(.add, size: 13)
                                .foregroundColor(DesignSystem.Colors.ink)
                                .frame(width: 36, height: 36)
                                .background(
                                    RoundedRectangle(cornerRadius: DesignSystem.Radius.control, style: .continuous)
                                        .fill(DesignSystem.Colors.inset)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: DesignSystem.Radius.control, style: .continuous)
                                        .stroke(DesignSystem.Colors.line, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .fastTooltip("Add custom interview stage")
                        .popover(isPresented: $showingAddCustomInterviewStage, arrowEdge: .top) {
                            AddCustomValuePopover(
                                title: "Add interview stage",
                                placeholder: "Onsite",
                                text: $customInterviewStageText,
                                onCancel: { showingAddCustomInterviewStage = false },
                                onAdd: {
                                    CustomValuesStore.addCustomInterviewStage(customInterviewStageText)
                                    let value = customInterviewStageText.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !value.isEmpty {
                                        viewModel.interviewStage = .custom(value)
                                    }
                                    customInterviewStageText = ""
                                    showingAddCustomInterviewStage = false
                                }
                            )
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Next follow-up")
                        .typography(.body)
                        .foregroundColor(DesignSystem.Colors.ink2)
                    DateField("Next follow-up", date: optionalDate(\.nextFollowUpDate, isSet: \.hasFollowUpDate))
                        .frame(minHeight: 42)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Job description")
                    .typography(.body)
                    .foregroundColor(DesignSystem.Colors.ink2)

                TextEditor(text: $viewModel.jobDescription)
                    .typography(.body)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .frame(minHeight: 120)
                    .background(
                        RoundedRectangle(cornerRadius: DesignSystem.Radius.control, style: .continuous)
                            .fill(DesignSystem.Colors.inset)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignSystem.Radius.control, style: .continuous)
                            .stroke(DesignSystem.Colors.line, lineWidth: 1)
                    )
            }

            if !viewModel.validationErrors.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(viewModel.validationErrors, id: \.self) { error in
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .typography(.caption)
                            .foregroundColor(DesignSystem.Colors.destructive)
                    }
                }
                .padding(12)
                .background(DesignSystem.Colors.destructive.opacity(colorScheme == .dark ? 0.14 : 0.10))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .onAppear {
            viewModel.ensureDefaultCycleSelection(from: cycleOptions)
        }
        #else
        Form {
            // Basic Info Section
            Section("Basic information") {
                TextField("Company Name *", text: $viewModel.companyName)

                TextField("Role / Position *", text: $viewModel.role)

                TextField("Location *", text: $viewModel.location)

                Picker("Seniority", selection: $viewModel.seniorityOverride) {
                    Text("Auto").tag(nil as SeniorityBand?)
                    ForEach(SeniorityBand.allCases) { band in
                        Text(band.title).tag(band as SeniorityBand?)
                    }
                }

                TextField("Job URL", text: $viewModel.jobURL)
                    .onChange(of: viewModel.jobURL) { _, _ in
                        viewModel.onJobURLChanged()
                    }

                if !cycleOptions.isEmpty {
                    Picker("Search cycle", selection: $viewModel.selectedCycleID) {
                        Text("No cycle").tag(nil as UUID?)
                        ForEach(cycleOptions) { cycle in
                            Text(cyclePickerTitle(for: cycle)).tag(cycle.id as UUID?)
                        }
                    }
                }
            }

            // Status Section
            Section("Status & priority") {
                Picker("Status", selection: $viewModel.status) {
                    ForEach(statusOptions) { status in
                        Label(status.displayName, systemImage: status.icon)
                            .tag(status)
                    }
                }

                Button("Add custom status") { showingAddCustomStatus = true }

                Picker("Priority", selection: $viewModel.priority) {
                    ForEach(Priority.allCases) { priority in
                        Label(priority.displayName, systemImage: priority.icon)
                            .tag(priority)
                    }
                }

                Picker("Interview stage", selection: $viewModel.interviewStage) {
                    Text("Not set").tag(nil as InterviewStage?)
                    ForEach(interviewStageOptions) { stage in
                        Label(stage.displayName, systemImage: stage.icon)
                            .tag(stage as InterviewStage?)
                    }
                }

                Button("Add custom interview stage") { showingAddCustomInterviewStage = true }
            }

            // Source & Platform Section
            Section("Source & platform") {
                Picker("Source", selection: $viewModel.source) {
                    ForEach(sourceOptions) { source in
                        Label(source.displayName, systemImage: source.icon)
                            .tag(source)
                    }
                }

                Button("Add custom source") { showingAddCustomSource = true }

                Picker("Platform", selection: $viewModel.platform) {
                    ForEach(Platform.allCases) { platform in
                        Text(platform.displayName)
                            .tag(platform)
                    }
                }
            }

            // Salary Section
            Section("Compensation") {
                Picker("Currency", selection: $viewModel.currency) {
                    ForEach(Currency.allCases) { currency in
                        Text("\(currency.displayName) (\(currency.symbol))")
                            .tag(currency)
                    }
                }

                HStack {
                    TextField("Posted base min", text: $viewModel.salaryMinString)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif

                    Text("to")
                        .foregroundColor(DesignSystem.Colors.ink2)

                    TextField("Posted base max", text: $viewModel.salaryMaxString)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                }

                HStack {
                    TextField("Posted bonus", text: $viewModel.postedBonusString)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif

                    TextField("Posted equity", text: $viewModel.postedEquityString)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                }

                Toggle("Track expected compensation", isOn: $viewModel.showExpectedCompensation)
                    .inkSwitchOnPhone()

                if viewModel.showExpectedCompensation {
                    HStack {
                        TextField("Expected base min", text: $viewModel.expectedSalaryMinString)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif

                        Text("to")
                            .foregroundColor(DesignSystem.Colors.ink2)

                        TextField("Expected base max", text: $viewModel.expectedSalaryMaxString)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                    }

                    HStack {
                        TextField("Expected bonus", text: $viewModel.expectedBonusString)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif

                        TextField("Expected equity", text: $viewModel.expectedEquityString)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                    }
                }

                Toggle("Track final offer compensation", isOn: $viewModel.showOfferCompensation)
                    .inkSwitchOnPhone()

                if viewModel.showOfferCompensation {
                    HStack {
                        TextField("Offer base", text: $viewModel.offerBaseString)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif

                        TextField("Offer bonus", text: $viewModel.offerBonusString)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif

                        TextField("Equity (4yr est.)", text: $viewModel.offerEquityString)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                    }

                    TextField("PTO", text: $viewModel.offerPTOText)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("PTO score")
                            .foregroundColor(DesignSystem.Colors.ink2)
                        ScoreSegments(rating: scoreBinding($viewModel.offerPTOScoreString), minRating: 0, size: 18)
                    }

                    TextField("Remote policy", text: $viewModel.offerRemotePolicyText)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Remote policy score")
                            .foregroundColor(DesignSystem.Colors.ink2)
                        ScoreSegments(rating: scoreBinding($viewModel.offerRemotePolicyScoreString), minRating: 0, size: 18)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Growth score")
                            .foregroundColor(DesignSystem.Colors.ink2)
                        ScoreSegments(rating: scoreBinding($viewModel.offerGrowthScoreString), minRating: 0, size: 18)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Team/Culture Fit")
                            .foregroundColor(DesignSystem.Colors.ink2)
                        ScoreSegments(rating: scoreBinding($viewModel.offerTeamCultureFitScoreString), minRating: 0, size: 18)
                    }
                }
            }

            // Dates Section
            Section("Dates") {
                LabeledContent("Applied on") {
                    DateField("Applied on", date: optionalDate(\.appliedDate, isSet: \.hasAppliedDate), kind: .past)
                }
                LabeledContent("Follow-up reminder") {
                    DateField("Follow-up reminder", date: optionalDate(\.nextFollowUpDate, isSet: \.hasFollowUpDate))
                }
                LabeledContent("Posted on") {
                    DateField("Posted on", date: optionalDate(\.postedAt, isSet: \.hasPostedAt), kind: .past)
                }
                LabeledContent("Application deadline") {
                    DateField("Application deadline", date: optionalDate(\.applicationDeadline, isSet: \.hasApplicationDeadline))
                }

                Toggle("Add to apply queue", isOn: $viewModel.isInApplyQueue)
                    .inkSwitchOnPhone()
                    .disabled(viewModel.status != .saved)
            }

            // Description Section
            Section("Job description") {
                TextEditor(text: $viewModel.jobDescription)
                    .frame(minHeight: 100)
            }

            // Validation Errors
            if !viewModel.validationErrors.isEmpty {
                Section {
                    ForEach(viewModel.validationErrors, id: \.self) { error in
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundColor(DesignSystem.Colors.destructive)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showingAddCustomStatus) {
            NavigationStack {
                AddCustomValuePopover(
                    title: "Add custom status",
                    placeholder: "On Hold",
                    text: $customStatusText,
                    onCancel: { showingAddCustomStatus = false },
                    onAdd: {
                        CustomValuesStore.addCustomStatus(customStatusText)
                        let value = customStatusText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !value.isEmpty {
                            viewModel.status = .custom(value)
                        }
                        customStatusText = ""
                        showingAddCustomStatus = false
                    }
                )
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .sheet(isPresented: $showingAddCustomSource) {
            NavigationStack {
                AddCustomValuePopover(
                    title: "Add custom source",
                    placeholder: "Recruiter",
                    text: $customSourceText,
                    onCancel: { showingAddCustomSource = false },
                    onAdd: {
                        CustomValuesStore.addCustomSource(customSourceText)
                        let value = customSourceText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !value.isEmpty {
                            viewModel.source = .custom(value)
                        }
                        customSourceText = ""
                        showingAddCustomSource = false
                    }
                )
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .sheet(isPresented: $showingAddCustomInterviewStage) {
            NavigationStack {
                AddCustomValuePopover(
                    title: "Add interview stage",
                    placeholder: "Onsite",
                    text: $customInterviewStageText,
                    onCancel: { showingAddCustomInterviewStage = false },
                    onAdd: {
                        CustomValuesStore.addCustomInterviewStage(customInterviewStageText)
                        let value = customInterviewStageText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !value.isEmpty {
                            viewModel.interviewStage = .custom(value)
                        }
                        customInterviewStageText = ""
                        showingAddCustomInterviewStage = false
                    }
                )
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .onAppear {
            viewModel.ensureDefaultCycleSelection(from: cycleOptions)
        }
        #endif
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

    @ViewBuilder
    private func scoreField(label: String, rating: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .typography(.caption)
                .foregroundColor(DesignSystem.Colors.ink2)
            ScoreSegments(rating: rating, minRating: 0, size: 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func qualitativeScoreRow(title: String, rating: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
            ScoreSegments(rating: rating, minRating: 0, size: 18)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AddCustomValuePopover: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    let onCancel: () -> Void
    let onAdd: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title)
                    .typography(.headline)
                Spacer()
                Button {
                    onCancel()
                } label: {
                    Icon(.close, size: 16)
                        .foregroundColor(DesignSystem.Colors.ink2)
                        .frame(width: 28, height: 28)
                        .background(DesignSystem.Colors.inset)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }

            TextField("", text: $text, prompt: Text(placeholder))
                .textFieldStyle(.plain)
                .appInput()

            HStack {
                Button("Cancel") { onCancel() }
                    .buttonStyle(.quiet)

                Spacer()

                Button("Add") { onAdd() }
                    .buttonStyle(.ink)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 340)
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

#if os(macOS)
private struct LabeledTextField: View {
    let label: String
    let placeholder: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label)
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)

            TextField("", text: $text, prompt: Text(placeholder))
                .textFieldStyle(.plain)
                .appInput()
        }
    }
}

private struct LabeledPicker<SelectionValue: Hashable, Content: View>: View {
    let label: String
    @Binding var selection: SelectionValue
    let content: () -> Content

    init(label: String, selection: Binding<SelectionValue>, @ViewBuilder content: @escaping () -> Content) {
        self.label = label
        self._selection = selection
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label)
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)

            Picker("", selection: $selection) { content() }
                .labelsHidden()
                .pickerStyle(.menu)
                .appInput()
        }
    }
}

private struct LabeledOptionalPicker<SelectionValue: Hashable, Content: View>: View {
    let label: String
    @Binding var selection: SelectionValue?
    let content: () -> Content

    init(label: String, selection: Binding<SelectionValue?>, @ViewBuilder content: @escaping () -> Content) {
        self.label = label
        self._selection = selection
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label)
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)

            Picker("", selection: $selection) { content() }
                .labelsHidden()
                .pickerStyle(.menu)
                .appInput()
        }
    }
}
#endif

#Preview {
    ManualEntryFormView(viewModel: AddEditApplicationViewModel())
}
