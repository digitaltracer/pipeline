import SwiftUI
import PipelineKit

struct FollowUpDrafterView: View {
    @State var viewModel: FollowUpDrafterViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @State private var showingLogSentEmail = false

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoading {
                    loadingView
                } else if viewModel.hasResult {
                    editorView
                } else if let error = viewModel.error {
                    errorView(error)
                } else {
                    emptyView
                }
            }
            .navigationTitle("Draft follow-up")
            #if os(macOS)
            .frame(minWidth: 500, idealWidth: 600, minHeight: 450, idealHeight: 600)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                if viewModel.hasResult {
                    ToolbarItem(placement: .automatic) {
                        Button {
                            showingLogSentEmail = true
                        } label: {
                            Label("Log sent", systemImage: "checkmark.circle")
                        }
                    }
                    ToolbarItem(placement: .automatic) {
                        Button {
                            viewModel.copyToClipboard()
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                    }
                    ToolbarItem(placement: .automatic) {
                        Button {
                            if let url = viewModel.mailtoURL {
                                openURL(url)
                            }
                        } label: {
                            Label("Mail", systemImage: "envelope")
                        }
                    }
                }
                ToolbarItem(placement: .automatic) {
                    Button {
                        Task { await viewModel.generate() }
                    } label: {
                        Label(
                            viewModel.hasResult ? "Regenerate" : "Generate",
                            systemImage: viewModel.hasResult ? "arrow.clockwise" : "sparkles"
                        )
                    }
                    .disabled(viewModel.isLoading)
                }
            }
        }
        .sheet(isPresented: $showingLogSentEmail) {
            LogSentEmailView(
                application: viewModel.applicationForLogging,
                suggestedSubject: viewModel.editableSubject,
                suggestedBody: viewModel.editableBody
            )
        }
    }

    // MARK: - States

    private var loadingView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .scaleEffect(1.2)
            Text("Drafting follow-up email...")
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyView: some View {
        VStack(spacing: 16) {
            Icon(.email, size: 40)
                .foregroundColor(DesignSystem.Colors.ink2)
            Text("Generate a follow-up email")
                .typography(.headline)
            Text("AI will draft a professional follow-up email based on your application details and interview history.")
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            if viewModel.daysSinceLastContact > 0 {
                Text("\(viewModel.daysSinceLastContact) days since last contact")
                    .typography(.caption)
                    .foregroundColor(DesignSystem.Colors.warning)
            }

            Button {
                Task { await viewModel.generate() }
            } label: {
                AppLabel("Draft email", icon: .ai)
            }
            .buttonStyle(.ink)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Icon(.warning, size: 36)
                .foregroundColor(DesignSystem.Colors.warning)
            Text(message)
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                Task { await viewModel.generate() }
            } label: {
                AppLabel("Try again", icon: .refresh)
            }
            .buttonStyle(.ink)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Editor

    private var editorView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Subject
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Icon(.article, size: 16)
                            .foregroundColor(DesignSystem.Colors.ink)
                        Text("Subject")
                            .typography(.body).fontWeight(.semibold)
                            .foregroundColor(DesignSystem.Colors.ink2)
                    }

                    TextField("Subject", text: $viewModel.editableSubject)
                        .textFieldStyle(.roundedBorder)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .appCard(elevated: true)

                // Body
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Icon(.article, size: 16)
                            .foregroundColor(DesignSystem.Colors.ink)
                        Text("Body")
                            .typography(.body).fontWeight(.semibold)
                            .foregroundColor(DesignSystem.Colors.ink2)
                    }

                    TextEditor(text: $viewModel.editableBody)
                        .typography(.body)
                        .frame(minHeight: 250)
                        #if os(macOS)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(DesignSystem.Colors.inset.opacity(0.5))
                        )
                        #endif
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .appCard(elevated: true)

                // Actions
                HStack(spacing: 12) {
                    Button {
                        viewModel.copyToClipboard()
                    } label: {
                        AppLabel("Copy to Clipboard", icon: .copy)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.quiet)

                    Button {
                        if let url = viewModel.mailtoURL {
                            openURL(url)
                        }
                    } label: {
                        AppLabel("Open in Mail", icon: .email)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.ink)
                }

                Button {
                    showingLogSentEmail = true
                } label: {
                    AppLabel("Log sent email", icon: .success)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.quiet)
                .padding(16)
            }
            .padding(20)
        }
    }
}

struct ReferralRequestDraftView: View {
    @State var viewModel: ReferralRequestViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    @State private var successMessage: String?
    @State private var actionErrorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoading {
                    loadingView
                } else if viewModel.hasResult {
                    editorView
                } else if let error = viewModel.error {
                    errorView(error)
                } else {
                    emptyView
                }
            }
            .navigationTitle("Ask for Referral")
            #if os(macOS)
            .frame(minWidth: 520, idealWidth: 640, minHeight: 480, idealHeight: 640)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                if viewModel.hasResult {
                    ToolbarItem(placement: .automatic) {
                        Button {
                            viewModel.copyToClipboard()
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                    }
                    ToolbarItem(placement: .automatic) {
                        Button {
                            if let url = viewModel.mailtoURL {
                                openURL(url)
                            }
                        } label: {
                            Label("Mail", systemImage: "envelope")
                        }
                        .disabled(!viewModel.canSendEmail)
                    }
                    ToolbarItem(placement: .automatic) {
                        Button {
                            logReferral()
                        } label: {
                            Label("Log sent", systemImage: "checkmark.circle")
                        }
                    }
                }
                ToolbarItem(placement: .automatic) {
                    Button {
                        Task { await viewModel.generate() }
                    } label: {
                        Label(
                            viewModel.hasResult ? "Regenerate" : "Generate",
                            systemImage: viewModel.hasResult ? "arrow.clockwise" : "sparkles"
                        )
                    }
                    .disabled(viewModel.isLoading)
                }
            }
        }
        .alert("Referral request", isPresented: Binding(
            get: { successMessage != nil || actionErrorMessage != nil },
            set: { if !$0 { successMessage = nil; actionErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(successMessage ?? actionErrorMessage ?? "")
        }
    }

    private var loadingView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .scaleEffect(1.2)
            Text("Drafting referral request...")
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyView: some View {
        VStack(spacing: 16) {
            Icon(.addContact, size: 40)
                .foregroundColor(DesignSystem.Colors.ink2)
            Text("Draft a referral request")
                .typography(.headline)
            Text("Pipeline will draft a warm, concise request tailored to the role, company, and your current resume.")
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            if !viewModel.canSendEmail {
                Text("This connection has no email address yet. You can still draft and copy outreach text.")
                    .typography(.caption)
                    .foregroundColor(DesignSystem.Colors.warning)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            Button {
                Task { await viewModel.generate() }
            } label: {
                AppLabel("Draft request", icon: .ai)
            }
            .buttonStyle(.ink)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Icon(.warning, size: 36)
                .foregroundColor(DesignSystem.Colors.warning)
            Text(message)
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                Task { await viewModel.generate() }
            } label: {
                AppLabel("Try again", icon: .refresh)
            }
            .buttonStyle(.ink)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var editorView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Icon(.profile, size: 16)
                            .foregroundColor(DesignSystem.Colors.ink)
                        Text(viewModel.displayName)
                            .typography(.headline)
                        Spacer()
                        if !viewModel.canSendEmail {
                            Text("No email")
                                .typography(.caption).fontWeight(.semibold)
                                .foregroundColor(DesignSystem.Colors.warning)
                        }
                    }

                    if let relationship = viewModel.relationship, !relationship.isEmpty {
                        Text(relationship)
                            .typography(.body)
                            .foregroundColor(DesignSystem.Colors.ink2)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .appCard(elevated: true)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Icon(.article, size: 16)
                            .foregroundColor(DesignSystem.Colors.ink)
                        Text("Subject")
                            .typography(.body).fontWeight(.semibold)
                            .foregroundColor(DesignSystem.Colors.ink2)
                    }

                    TextField("Subject", text: $viewModel.editableSubject)
                        .textFieldStyle(.roundedBorder)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .appCard(elevated: true)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Icon(.article, size: 16)
                            .foregroundColor(DesignSystem.Colors.ink)
                        Text("Body")
                            .typography(.body).fontWeight(.semibold)
                            .foregroundColor(DesignSystem.Colors.ink2)
                    }

                    TextEditor(text: $viewModel.editableBody)
                        .typography(.body)
                        .frame(minHeight: 260)
                        #if os(macOS)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(DesignSystem.Colors.inset.opacity(0.5))
                        )
                        #endif
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .appCard(elevated: true)

                HStack(spacing: 12) {
                    Button {
                        viewModel.copyToClipboard()
                    } label: {
                        AppLabel("Copy to Clipboard", icon: .copy)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.quiet)

                    Button {
                        if let url = viewModel.mailtoURL {
                            openURL(url)
                        }
                    } label: {
                        AppLabel("Open in Mail", icon: .email)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.ink)
                    .disabled(!viewModel.canSendEmail)
                }

                Button {
                    logReferral()
                } label: {
                    AppLabel("Log sent referral", icon: .success)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.quiet)
                .padding(16)
            }
            .padding(20)
        }
    }

    private func logReferral() {
        do {
            _ = try viewModel.logSentReferral()
            successMessage = "Referral outreach logged."
        } catch {
            actionErrorMessage = error.localizedDescription
        }
    }
}

struct CoverLetterEditorView: View {
    @State var viewModel: CoverLetterEditorViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoading && !viewModel.hasResult {
                    loadingView
                } else if viewModel.hasResult {
                    editorView
                } else if let error = viewModel.error {
                    errorView(error)
                } else {
                    emptyView
                }
            }
            .navigationTitle("Cover letter")
            #if os(macOS)
            .frame(minWidth: 720, idealWidth: 860, minHeight: 620, idealHeight: 760)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                if viewModel.hasResult {
                    ToolbarItem(placement: .automatic) {
                        Button {
                            viewModel.copyToClipboard()
                        } label: {
                            Label("Copy text", systemImage: "doc.on.doc")
                        }
                    }
                    ToolbarItem(placement: .automatic) {
                        Button {
                            viewModel.saveTextVersion()
                        } label: {
                            Label("Save text", systemImage: "square.and.arrow.down")
                        }
                    }
                    #if os(macOS)
                    ToolbarItem(placement: .automatic) {
                        Button {
                            Task { await viewModel.exportPDF() }
                        } label: {
                            Label(
                                viewModel.isExportingPDF ? "Exporting PDF..." : "Export PDF",
                                systemImage: "doc.richtext"
                            )
                        }
                        .disabled(viewModel.isExportingPDF)
                    }
                    #endif
                }
                ToolbarItem(placement: .automatic) {
                    Button {
                        Task { await viewModel.generate() }
                    } label: {
                        Label(
                            viewModel.hasResult ? "Regenerate all" : "Generate",
                            systemImage: viewModel.hasResult ? "arrow.clockwise" : "sparkles"
                        )
                    }
                    .disabled(viewModel.isLoading)
                }
            }
        }
    }

    private var loadingView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .scaleEffect(1.2)
            Text("Generating tailored cover letter...")
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyView: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 18)
                    .fill(DesignSystem.Colors.ink.opacity(0.12))
                    .frame(width: 74, height: 74)
                Icon(.search, size: 30)
                    .foregroundColor(DesignSystem.Colors.ink)
            }

            Text("Generate a tailored cover letter")
                .typography(.headline)

            Text("Pipeline will use your latest tailored resume when available, fall back to your master resume, and map your experience directly to this job description.")
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)

            tonePicker
                .padding(.horizontal, 24)

            Button {
                Task { await viewModel.generate() }
            } label: {
                AppLabel("Generate cover letter", icon: .ai)
            }
            .buttonStyle(.ink)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Icon(.warning, size: 36)
                .foregroundColor(DesignSystem.Colors.warning)
            Text(message)
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            tonePicker
                .padding(.horizontal, 32)
            Button {
                Task { await viewModel.generate() }
            } label: {
                AppLabel("Try again", icon: .refresh)
            }
            .buttonStyle(.ink)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var editorView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard
                toneCard

                if let error = viewModel.error {
                    banner(
                        text: error,
                        systemImage: "exclamationmark.triangle.fill",
                        tint: DesignSystem.Colors.warning
                    )
                } else if let notice = viewModel.notice {
                    banner(
                        text: notice,
                        systemImage: "checkmark.circle.fill",
                        tint: DesignSystem.Colors.ink
                    )
                }

                sectionCard(
                    title: "Greeting",
                    icon: "hand.wave",
                    isBusy: viewModel.isRegenerating(.greeting)
                ) {
                    Task { await viewModel.regenerateSection(.greeting) }
                } content: {
                    sectionEditor(
                        text: Binding(
                            get: { viewModel.editableGreeting },
                            set: { viewModel.updateGreeting($0) }
                        ),
                        minHeight: 84
                    )
                }

                sectionCard(
                    title: "Hook",
                    icon: "bolt.fill",
                    isBusy: viewModel.isRegenerating(.hook)
                ) {
                    Task { await viewModel.regenerateSection(.hook) }
                } content: {
                    sectionEditor(
                        text: Binding(
                            get: { viewModel.editableHookParagraph },
                            set: { viewModel.updateHookParagraph($0) }
                        ),
                        minHeight: 140
                    )
                }

                ForEach(Array(viewModel.editableBodyParagraphs.enumerated()), id: \.offset) { index, _ in
                    sectionCard(
                        title: "Body Paragraph \(index + 1)",
                        icon: "text.alignleft",
                        isBusy: viewModel.isRegenerating(.body(index))
                    ) {
                        Task { await viewModel.regenerateSection(.body(index)) }
                    } content: {
                        sectionEditor(
                            text: Binding(
                                get: { viewModel.editableBodyParagraphs[index] },
                                set: { viewModel.updateBodyParagraph($0, at: index) }
                            ),
                            minHeight: 150
                        )
                    }
                }

                sectionCard(
                    title: "Closing",
                    icon: "signature",
                    isBusy: viewModel.isRegenerating(.closing)
                ) {
                    Task { await viewModel.regenerateSection(.closing) }
                } content: {
                    sectionEditor(
                        text: Binding(
                            get: { viewModel.editableClosingParagraph },
                            set: { viewModel.updateClosingParagraph($0) }
                        ),
                        minHeight: 110
                    )
                }
            }
            .padding(20)
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(DesignSystem.Colors.ink.opacity(0.12))
                        .frame(width: 54, height: 54)
                    Icon(.resume, size: 24)
                        .foregroundColor(DesignSystem.Colors.ink)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Cover letter generator")
                        .typography(.headline).fontWeight(.semibold)
                    Text("For \(viewModel.companyName) · \(viewModel.roleTitle)")
                        .typography(.body)
                        .foregroundColor(DesignSystem.Colors.ink2)
                }
            }

            HStack(spacing: 10) {
                if let sourceResumeLabel = viewModel.sourceResumeLabel {
                    chip(label: sourceResumeLabel, systemImage: "doc.text")
                }

                if let autosaveStatusText = viewModel.autosaveStatusText {
                    chip(label: autosaveStatusText, systemImage: "checkmark.circle")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(elevated: true)
    }

    private var toneCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppLabel("Tone", icon: .search)
                .typography(.body).fontWeight(.semibold)
                .foregroundColor(DesignSystem.Colors.ink2)
            tonePicker
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(elevated: true)
    }

    private var tonePicker: some View {
        HStack(spacing: 10) {
            ForEach(CoverLetterTone.allCases) { tone in
                Button {
                    viewModel.updateTone(tone)
                } label: {
                    VStack(spacing: 6) {
                        Text(tone.displayName)
                            .typography(.headline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text(tone.subtitle)
                            .typography(.caption)
                            .foregroundColor(DesignSystem.Colors.ink2)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(
                                viewModel.editableTone == tone
                                    ? DesignSystem.Colors.ink.opacity(colorScheme == .dark ? 0.18 : 0.1)
                                    : DesignSystem.Colors.inset
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(
                                viewModel.editableTone == tone ? DesignSystem.Colors.ink : DesignSystem.Colors.line,
                                lineWidth: viewModel.editableTone == tone ? 1.5 : 1
                            )
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func banner(text: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .foregroundColor(tint)
            Text(text)
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(tint.opacity(colorScheme == .dark ? 0.14 : 0.09))
        )
    }

    private func chip(label: String, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
            Text(label)
        }
        .typography(.caption)
        .foregroundColor(DesignSystem.Colors.ink2)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(DesignSystem.Colors.inset))
    }

    private func sectionCard<Content: View>(
        title: String,
        icon: String,
        isBusy: Bool,
        onRegenerate: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: icon)
                    .typography(.body).fontWeight(.semibold)
                    .foregroundColor(DesignSystem.Colors.ink2)

                Spacer()

                Button {
                    onRegenerate()
                } label: {
                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        AppLabel("Regenerate", icon: .refresh)
                    }
                }
                .buttonStyle(.quiet)
                .disabled(isBusy || viewModel.isLoading)
            }

            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(elevated: true)
    }

    private func sectionEditor(text: Binding<String>, minHeight: CGFloat) -> some View {
        TextEditor(text: text)
            .typography(.body)
            .frame(minHeight: minHeight)
            #if os(macOS)
            .scrollContentBackground(.hidden)
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(DesignSystem.Colors.inset.opacity(0.55))
            )
            #endif
    }
}
