import SwiftUI
import SwiftData
import PipelineKit

struct ActivityEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \Contact.fullName) private var contacts: [Contact]

    let application: JobApplication
    let activityToEdit: ApplicationActivity?
    let defaultKind: ApplicationActivityKind

    @State private var selectedKind: ApplicationActivityKind
    @State private var occurredAt: Date
    @State private var selectedContactID: UUID?
    @State private var interviewStage: InterviewStage
    @State private var scheduledDurationMinutes: Int
    @State private var rating: Int
    @State private var emailSubject: String
    @State private var emailBodySnapshot: String
    @State private var notes: String
    @State private var saveErrorMessage: String?
    @FocusState private var focusedEditor: EditorField?

    private let viewModel = ApplicationDetailViewModel()

    private enum EditorField: Hashable {
        case emailBody
        case notes
    }

    init(
        application: JobApplication,
        activityToEdit: ApplicationActivity? = nil,
        defaultKind: ApplicationActivityKind = .note
    ) {
        self.application = application
        self.activityToEdit = activityToEdit
        self.defaultKind = defaultKind
        _selectedKind = State(initialValue: activityToEdit?.kind ?? defaultKind)
        _occurredAt = State(initialValue: activityToEdit?.occurredAt ?? Date())
        _selectedContactID = State(initialValue: activityToEdit?.contact?.id)
        _interviewStage = State(initialValue: activityToEdit?.interviewStage ?? .phoneScreen)
        _scheduledDurationMinutes = State(initialValue: activityToEdit?.scheduledDurationMinutes ?? 60)
        _rating = State(initialValue: activityToEdit?.rating ?? 3)
        _emailSubject = State(initialValue: activityToEdit?.emailSubject ?? "")
        _emailBodySnapshot = State(initialValue: activityToEdit?.emailBodySnapshot ?? "")
        _notes = State(initialValue: activityToEdit?.notes ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(applicationContextLine)
                        .typography(.footnote)
                        .foregroundStyle(DesignSystem.Colors.ink2)
                        .frame(maxWidth: .infinity)
                    kindPicker
                    whenCard
                    if selectedKind == .interview { interviewCard }
                    if selectedKind == .email { emailCard }
                    notesCard
                }
                .padding(.horizontal, DesignSystem.Spacing.margin)
                .padding(.vertical, DesignSystem.Spacing.sm)
            }
            .background(DesignSystem.Colors.ground.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .navigationTitle(navigationTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(DesignSystem.Colors.ink2)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 600, minHeight: 640, idealHeight: 720)
        #endif
        .alert("Unable to Save Activity", isPresented: Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveErrorMessage ?? "An unknown error occurred.")
        }
    }

    /// Interview, Email, Call, Text or Note as five tiles; the chosen one is ink.
    private var kindPicker: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            ForEach(ApplicationActivityKind.manualCases) { kind in
                let isOn = kind == selectedKind
                Button {
                    selectedKind = kind
                } label: {
                    VStack(spacing: 6) {
                        Icon(kind.appIcon, size: 22)
                        Text(kind.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(isOn ? DesignSystem.Colors.onInk : DesignSystem.Colors.ink2)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background(isOn ? DesignSystem.Colors.ink : DesignSystem.Colors.inset, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(kind.displayName)
                .accessibilityIdentifier(kind.displayName)
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
    }

    private var whenCard: some View {
        VStack(spacing: 0) {
            formRow("When") {
                DatePicker("", selection: $occurredAt, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    #if os(macOS)
                    .datePickerStyle(.compact)
                    #endif
            }
            Hairline()
            formRow("Contact") {
                Menu {
                    Picker("Contact", selection: $selectedContactID) {
                        Text("No contact").tag(nil as UUID?)
                        ForEach(suggestedContacts) { contact in
                            Text(contact.fullName).tag(Optional(contact.id))
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    HStack(spacing: 6) {
                        Text(suggestedContacts.first { $0.id == selectedContactID }?.fullName ?? "No contact")
                            .typography(.body)
                            .fontWeight(.semibold)
                            .foregroundStyle(selectedContactID == nil ? DesignSystem.Colors.ink2 : DesignSystem.Colors.ink)
                        Icon(.expand, size: 14).foregroundStyle(DesignSystem.Colors.ink3)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                #if os(macOS)
                .menuStyle(.button).buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                #endif
                .accessibilityLabel("Contact")
            }
        }
        .appCard(cornerRadius: DesignSystem.Radius.card, shadow: true)
    }

    private var interviewCard: some View {
        VStack(spacing: 0) {
            formRow("Stage") {
                ChipMenu(title: interviewStage.displayName, accessibilityLabel: "Stage: \(interviewStage.displayName)") {
                    Picker("Stage", selection: $interviewStage) {
                        ForEach(InterviewStage.allCases) { stage in
                            Text(stage.displayName).tag(stage)
                        }
                    }
                    .pickerStyle(.inline)
                }
            }
            Hairline()
            formRow("Duration") {
                HStack(spacing: 0) {
                    stepButton(.remove, label: "Shorter") { stepDuration(by: -1) }
                    Text("\(scheduledDurationMinutes) min")
                        .typography(.body)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(DesignSystem.Colors.ink)
                        .frame(minWidth: 72)
                    stepButton(.add, label: "Longer") { stepDuration(by: 1) }
                }
                .background(DesignSystem.Colors.inset, in: Capsule())
                .accessibilityElement(children: .contain)
                .accessibilityValue("\(scheduledDurationMinutes) minutes")
            }
            Hairline()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Rating").typography(.body).foregroundStyle(DesignSystem.Colors.ink)
                    Spacer()
                    Text(ratingDescription.isEmpty ? "Not rated yet" : "\(rating) of 5")
                        .typography(.footnote)
                        .foregroundStyle(DesignSystem.Colors.ink3)
                }
                HStack(spacing: 4) {
                    ForEach(1 ... 5, id: \.self) { value in
                        Button { rating = value } label: {
                            VStack(spacing: 8) {
                                Capsule()
                                    .fill(value <= rating ? DesignSystem.Colors.ink : DesignSystem.Colors.line2)
                                    .frame(height: 8)
                                Text("\(value)").typography(.footnote).foregroundStyle(DesignSystem.Colors.ink2)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Rate \(value) of 5")
                        .accessibilityAddTraits(value == rating ? [.isSelected] : [])
                    }
                }
                if !ratingDescription.isEmpty {
                    Text(ratingDescription).typography(.caption).foregroundStyle(DesignSystem.Colors.ink3)
                }
            }
            .padding(.vertical, 14)
            .padding(.horizontal, DesignSystem.Spacing.md)
        }
        .appCard(cornerRadius: DesignSystem.Radius.card, shadow: true)
    }

    private var emailCard: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.ms) {
            Text("Subject").typography(.caption).foregroundStyle(DesignSystem.Colors.ink3)
            TextField("Subject line", text: $emailSubject)
                .textFieldStyle(.plain)
                .typography(.body)
                .padding(.horizontal, 12)
                .frame(minHeight: DesignSystem.dense(44, mac: 32))
                .background(DesignSystem.Colors.inset, in: RoundedRectangle(cornerRadius: DesignSystem.Radius.field, style: .continuous))
            Text("Email body").typography(.caption).foregroundStyle(DesignSystem.Colors.ink3)
            editor(text: $emailBodySnapshot, placeholder: "Paste the message, or the parts worth keeping.", field: .emailBody, minHeight: 150)
        }
        .padding(DesignSystem.Spacing.md)
        .appCard(cornerRadius: DesignSystem.Radius.card, shadow: true)
    }

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.ms) {
            Text(selectedKind == .email ? "Private notes" : "Notes").typography(.caption).foregroundStyle(DesignSystem.Colors.ink3)
            editor(text: $notes, placeholder: notesPlaceholder, field: .notes, minHeight: 130)
        }
        .padding(DesignSystem.Spacing.md)
        .appCard(cornerRadius: DesignSystem.Radius.card, shadow: true)
    }

    private var footer: some View {
        VStack(spacing: DesignSystem.Spacing.sm) {
            Text(footerMessage)
                .typography(.footnote)
                .foregroundStyle(DesignSystem.Colors.ink2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            Button { saveActivity() } label: {
                Text(primaryActionTitle).frame(maxWidth: .infinity)
            }
            .buttonStyle(.ink)
            .controlSize(.large)
            .accessibilityIdentifier("Save Activity")
        }
        .padding(.horizontal, DesignSystem.Spacing.margin)
        .padding(.top, DesignSystem.Spacing.sm)
        .padding(.bottom, DesignSystem.Spacing.ms)
        .background(DesignSystem.Colors.ground)
    }

    private func formRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: DesignSystem.Spacing.ms) {
            Text(label).typography(.body).foregroundStyle(DesignSystem.Colors.ink)
            Spacer(minLength: DesignSystem.Spacing.sm)
            content()
        }
        .padding(.vertical, 10)
        .padding(.horizontal, DesignSystem.Spacing.md)
        .frame(minHeight: 54)
    }

    private func stepButton(_ icon: AppIcon, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(icon, size: 18).foregroundStyle(DesignSystem.Colors.ink).frame(width: 44, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func stepDuration(by step: Int) {
        let options = durationOptions
        let index = options.firstIndex(of: scheduledDurationMinutes) ?? options.firstIndex { $0 > scheduledDurationMinutes } ?? 0
        scheduledDurationMinutes = options[min(max(index + step, 0), options.count - 1)]
    }

    private func editor(text: Binding<String>, placeholder: String, field: EditorField, minHeight: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, focusedEditor != field {
                Text(placeholder)
                    .typography(.body)
                    .foregroundStyle(DesignSystem.Colors.ink3)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .allowsHitTesting(false)
            }
            TextEditor(text: text)
                .typography(.body)
                .focused($focusedEditor, equals: field)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(minHeight: minHeight)
        }
        .background(DesignSystem.Colors.inset, in: RoundedRectangle(cornerRadius: DesignSystem.Radius.field, style: .continuous))
    }

    private var suggestedContacts: [Contact] {
        let linkedContacts = application.sortedContactLinks.compactMap(\.contact)
        let unlinkedContacts = contacts.filter { contact in
            !linkedContacts.contains(where: { $0.id == contact.id })
        }
        return linkedContacts + unlinkedContacts
    }

    private var navigationTitle: String {
        activityToEdit == nil ? "Log activity" : "Edit activity"
    }

    private var primaryActionTitle: String {
        activityToEdit == nil ? "Save activity" : "Update activity"
    }

    private var applicationContextLine: String {
        "\(application.companyName) · \(application.role)"
    }

    private var notesPlaceholder: String {
        switch selectedKind {
        case .interview:
            return "Summarize what happened, who attended, how it went, and what happens next."
        case .email:
            return "Add private notes, decisions, or follow-up context that should not live in the email snapshot."
        case .call, .text:
            return "Capture the key points, commitments, blockers, and any next step from the conversation."
        case .note:
            return "Write down anything important you want to preserve on the application timeline."
        case .statusChange, .followUp:
            return "Add supporting detail for this timeline entry."
        }
    }

    private var footerMessage: String {
        selectedKind == .interview
            ? interviewTimingHelperText
            : "Saved to this application's timeline."
    }

    private var durationOptions: [Int] {
        [15, 30, 45, 60, 90, 120, 180, 240]
    }

    private var ratingDescription: String {
        switch rating {
        case 1: return "Went poorly. Strong concerns or clear mismatch."
        case 2: return "Below expectations. Some notable issues came up."
        case 3: return "Average. Mostly neutral outcome."
        case 4: return "Strong conversation. Positive signals overall."
        case 5: return "Excellent. High confidence and clear momentum."
        default: return ""
        }
    }

    private func saveActivity() {
        do {
            try viewModel.saveActivity(
                activityToEdit,
                kind: selectedKind,
                occurredAt: occurredAt,
                notes: normalized(notes),
                contact: selectedContactID.flatMap { id in
                    contacts.first(where: { $0.id == id })
                },
                interviewStage: selectedKind == .interview ? interviewStage : nil,
                scheduledDurationMinutes: selectedKind == .interview ? scheduledDurationMinutes : nil,
                rating: selectedKind == .interview ? rating : nil,
                emailSubject: selectedKind == .email ? normalized(emailSubject) : nil,
                emailBodySnapshot: selectedKind == .email ? normalized(emailBodySnapshot) : nil,
                for: application,
                context: modelContext
            )
            dismiss()
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func normalized(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private var interviewTimingHelperText: String {
        if occurredAt > Date() {
            let endDate = Calendar.current.date(
                byAdding: .minute,
                value: scheduledDurationMinutes,
                to: occurredAt
            ) ?? occurredAt
            return "This interview is still ahead. You will get a reminder to debrief and rate it 30 minutes after \(endDate.formatted(date: .omitted, time: .shortened))."
        }

        return "If you log interviews in advance here, Pipeline can schedule the debrief reminder after they end."
    }
}
