import SwiftUI
import PipelineKit

struct InterviewPrepView: View {
    @State var viewModel: InterviewPrepViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoading {
                    loadingView
                } else if let result = viewModel.result {
                    resultView(result)
                } else if let error = viewModel.error {
                    errorView(error)
                } else {
                    emptyView
                }
            }
            .navigationTitle("Interview prep")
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
                            copyAll()
                        } label: {
                            Label("Copy all", systemImage: "doc.on.doc")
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
    }

    // MARK: - States

    private var loadingView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .scaleEffect(1.2)
            Text("Generating interview prep...")
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyView: some View {
        VStack(spacing: 16) {
            Icon(.ai, size: 40)
                .foregroundColor(DesignSystem.Colors.ink2)
            Text("Generate AI-powered interview prep materials")
                .typography(.headline)
            Text("Get likely questions, talking points, and company research tailored to this role.")
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                Task { await viewModel.generate() }
            } label: {
                AppLabel("Generate prep", icon: .ai)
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

    // MARK: - Result

    private func resultView(_ result: InterviewPrepResult) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !viewModel.personalQuestionHighlights.isEmpty || !viewModel.personalHistorySignals.isEmpty {
                    sectionView(
                        title: "From your history",
                        icon: "clock.arrow.trianglehead.counterclockwise.rotate.90",
                        color: DesignSystem.Colors.warning
                    ) {
                        VStack(alignment: .leading, spacing: 14) {
                            if !viewModel.personalHistorySignals.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Strengths & Gaps")
                                        .typography(.body).fontWeight(.semibold)

                                    ForEach(viewModel.personalHistorySignals, id: \.self) { signal in
                                        HStack(alignment: .top, spacing: 8) {
                                            Icon(.ai, size: 16)
                                                .foregroundColor(DesignSystem.Colors.warning)
                                                .padding(.top, 2)
                                            Text(signal)
                                                .typography(.body)
                                        }
                                    }
                                }
                            }

                            if !viewModel.personalQuestionHighlights.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Boosted personal questions")
                                        .typography(.body).fontWeight(.semibold)

                                    ForEach(Array(viewModel.personalQuestionHighlights.enumerated()), id: \.offset) { _, question in
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(question.question)
                                                .typography(.body)
                                            Text("\(question.companyName) • \(question.role)")
                                                .typography(.caption)
                                                .foregroundColor(DesignSystem.Colors.ink2)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Likely Questions
                if !result.likelyQuestions.isEmpty {
                    sectionView(
                        title: "Likely questions",
                        icon: "questionmark.circle.fill",
                        color: DesignSystem.Colors.ink
                    ) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(result.likelyQuestions.enumerated()), id: \.offset) { index, question in
                                HStack(alignment: .top, spacing: 10) {
                                    Text("\(index + 1).")
                                        .typography(.body)
                                        .fontWeight(.semibold)
                                        .foregroundColor(DesignSystem.Colors.ink2)
                                        .frame(width: 24, alignment: .trailing)
                                    Text(question)
                                        .typography(.body)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                }

                // Talking Points
                if !result.talkingPoints.isEmpty {
                    sectionView(
                        title: "Talking points",
                        icon: "text.bubble.fill",
                        color: DesignSystem.Colors.ink
                    ) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(result.talkingPoints.enumerated()), id: \.offset) { _, point in
                                HStack(alignment: .top, spacing: 10) {
                                    Icon(.success, size: 12)
                                        .foregroundColor(DesignSystem.Colors.ink)
                                        .padding(.top, 2)
                                    Text(point)
                                        .typography(.body)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                }

                if !result.questionsToAsk.isEmpty {
                    sectionView(
                        title: "Questions to Ask",
                        icon: "quote.bubble.fill",
                        color: DesignSystem.Colors.ink
                    ) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(result.questionsToAsk.enumerated()), id: \.offset) { _, question in
                                HStack(alignment: .top, spacing: 10) {
                                    Icon(.openExternal, size: 12)
                                        .foregroundColor(DesignSystem.Colors.ink)
                                        .padding(.top, 2)
                                    Text(question)
                                        .typography(.body)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                }

                // Company Research
                if !result.companyResearchSummary.isEmpty {
                    sectionView(
                        title: "Company research",
                        icon: "building.2.fill",
                        color: DesignSystem.Colors.ink
                    ) {
                        Text(result.companyResearchSummary)
                            .typography(.body)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(20)
        }
    }

    private func sectionView<Content: View>(
        title: String,
        icon: String,
        color: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundColor(color)
                Text(title)
                    .typography(.headline)
            }

            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(cornerRadius: 14, elevated: true, shadow: false)
    }

    // MARK: - Actions

    private func copyAll() {
        guard let result = viewModel.result else { return }

        var text = "INTERVIEW PREP\n\n"

        if !result.likelyQuestions.isEmpty {
            text += "LIKELY QUESTIONS\n"
            for (i, q) in result.likelyQuestions.enumerated() {
                text += "\(i + 1). \(q)\n"
            }
            text += "\n"
        }

        if !result.talkingPoints.isEmpty {
            text += "TALKING POINTS\n"
            for point in result.talkingPoints {
                text += "- \(point)\n"
            }
            text += "\n"
        }

        if !result.companyResearchSummary.isEmpty {
            text += "COMPANY RESEARCH\n\(result.companyResearchSummary)\n"
        }

        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}
