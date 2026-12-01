import SwiftUI
import PipelineKit

struct AIParseFormView: View {
    @Bindable var aiViewModel: AIParsingViewModel
    let onOpenSettings: (() -> Void)?
    var onReplayOnboarding: (() -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if !aiViewModel.isConfigured {
                notConfiguredState
            } else {
                configuredState
            }
        }
        .onAppear {
            aiViewModel.refreshConfiguration()
            aiViewModel.refreshPendingBrowserImport()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pipelinePendingJobImportDidChange)) { _ in
            aiViewModel.refreshPendingBrowserImport()
        }
        .animation(.easeInOut(duration: 0.18), value: aiViewModel.isLoading)
        .animation(.easeInOut(duration: 0.18), value: aiViewModel.parsedData != nil)
    }

    private var configuredState: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let pending = aiViewModel.pendingBrowserImport {
                pendingBrowserImportBanner(pending)
            }

            Text("Job link")
                .typography(.caption)
                .foregroundStyle(DesignSystem.Colors.ink3)

            HStack(alignment: .center, spacing: 8) {
                Icon(.link, size: 16).foregroundStyle(DesignSystem.Colors.ink3)
                TextField("Paste one or more job links", text: $aiViewModel.jobURL, axis: .vertical)
                    .textFieldStyle(.plain)
                    .typography(.body)
                    .lineLimit(1...4)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .accessibilityIdentifier("job-link")
                Button(action: triggerParse) {
                    Text(parseButtonTitle)
                }
                .buttonStyle(.ink)
                .controlSize(.small)
                .disabled(cannotParse)
                .accessibilityIdentifier("read-link")
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .frame(minHeight: DesignSystem.dense(44, mac: 32))
            .background(DesignSystem.Colors.inset, in: RoundedRectangle(cornerRadius: DesignSystem.Radius.field, style: .continuous))

            Text("Paste a link and the fields below fill themselves. Or skip it and type. One link per line reads several at once.")
                .typography(.footnote)
                .foregroundStyle(DesignSystem.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)
            Text("Reads with \(providerSummary)")
                .typography(.caption)
                .foregroundStyle(DesignSystem.Colors.ink3)

            if let error = aiViewModel.error {
                errorBanner(error)
            }

            if aiViewModel.browserHandoffURL != nil || aiViewModel.waitingForBrowserCapture {
                browserHandoffBanner
            }

            if aiViewModel.isLoading {
                loadingRow
            }

            if !aiViewModel.batchResults.isEmpty {
                batchResultsView
            }
        }
        .padding(DesignSystem.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .appCard(cornerRadius: DesignSystem.Radius.card, shadow: true)
    }

    private var notConfiguredState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Job link")
                .typography(.caption)
                .foregroundStyle(DesignSystem.Colors.ink3)

            HStack(alignment: .top, spacing: 12) {
                Icon(.apiKey).foregroundStyle(DesignSystem.Colors.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reading links needs an AI provider")
                        .typography(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(DesignSystem.Colors.ink)
                    Text("Add a provider key in Settings, then paste a link here. Or skip it and type the details below.")
                        .typography(.footnote)
                        .foregroundStyle(DesignSystem.Colors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: DesignSystem.Spacing.sm) {
                #if os(macOS)
                if let onOpenSettings {
                    Button("Open AI settings") { onOpenSettings() }
                        .buttonStyle(.quiet)
                        .controlSize(.small)
                } else {
                    SettingsLink { Text("Open AI settings") }
                        .buttonStyle(.quiet)
                        .controlSize(.small)
                }
                #else
                if let onOpenSettings {
                    Button("Open AI settings") { onOpenSettings() }
                        .buttonStyle(.quiet)
                        .controlSize(.small)
                }
                #endif
                if let onReplayOnboarding {
                    Button("See the guided tour again", action: onReplayOnboarding)
                        .buttonStyle(.ghost)
                        .controlSize(.small)
                }
            }
        }
        .padding(DesignSystem.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .appCard(cornerRadius: DesignSystem.Radius.card, shadow: true)
    }

    private var loadingRow: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
                .tint(DesignSystem.Colors.ink)

            Text("Fetching the page and extracting fields...")
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
        }
        .padding(.horizontal, 2)
    }

    private func pendingBrowserImportBanner(_ pending: PendingJobImport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Browser capture ready", systemImage: "puzzlepiece.extension.fill")
                .typography(.body).fontWeight(.semibold)

            Text(browserImportSummary(pending))
                .typography(.caption)
                .foregroundColor(DesignSystem.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)

            if !pending.capturedPage.attachments.isEmpty {
                pendingAttachmentChips(pending.capturedPage.attachments)
            }

            if aiViewModel.waitingImportCount > 1 {
                let moreCount = aiViewModel.waitingImportCount - 1
                Text("\(moreCount) more capture\(moreCount == 1 ? "" : "s") waiting")
                    .typography(.caption).fontWeight(.medium)
                    .foregroundColor(DesignSystem.Colors.ink2)
            }

            Button {
                Task { await aiViewModel.parsePendingBrowserImport() }
            } label: {
                AppLabel("Review with AI in Pipeline", icon: .ai)
            }
            .buttonStyle(.ink)
            .disabled(aiViewModel.isLoading)
        }
        .padding(12)
        .background(DesignSystem.Colors.ink.opacity(colorScheme == .dark ? 0.16 : 0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func pendingAttachmentChips(_ attachments: [JobCapturedAttachment]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(attachments) { attachment in
                HStack(spacing: 6) {
                    Image(systemName: attachmentSymbol(for: attachment.mimeType))
                        .foregroundColor(DesignSystem.Colors.ink)
                    Text(attachment.filename)
                        .typography(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let extracted = attachment.extractedText, !extracted.isEmpty {
                        Text("\u{2022} \(extracted.count.formatted()) chars")
                            .typography(.caption)
                            .foregroundColor(DesignSystem.Colors.ink2)
                    } else {
                        Text("\u{2022} no text extracted")
                            .typography(.caption)
                            .foregroundColor(DesignSystem.Colors.warning)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func attachmentSymbol(for mimeType: String?) -> String {
        let mime = (mimeType ?? "").lowercased()
        if mime == "application/pdf" || mime.contains("/pdf") { return "doc.richtext" }
        if mime.hasPrefix("image/") { return "photo" }
        if mime.hasPrefix("text/") { return "doc.plaintext" }
        return "paperclip"
    }

    private var browserHandoffBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                aiViewModel.waitingForBrowserCapture ? "Waiting for browser capture" : "Open this page in your browser",
                systemImage: "safari"
            )
            .typography(.body).fontWeight(.semibold)

            Text("Pipeline could not read enough content directly. Open the page in your browser, sign in if needed, then use the Pipeline extension to capture it.")
                .typography(.caption)
                .foregroundColor(DesignSystem.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)

            if let urlString = aiViewModel.browserHandoffURL,
               let url = URL(string: urlString) {
                Button {
                    aiViewModel.beginBrowserHandoff()
                    openURL(url)
                } label: {
                    AppLabel("Open in Browser", icon: .openExternal)
                }
                .buttonStyle(.quiet)
            }
        }
        .padding(12)
        .background(DesignSystem.Colors.warning.opacity(colorScheme == .dark ? 0.16 : 0.10))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Icon(.warning, size: 16)
                .foregroundColor(DesignSystem.Colors.destructive)

            Text(message)
                .typography(.caption)
                .foregroundColor(DesignSystem.Colors.destructive)
                .fixedSize(horizontal: false, vertical: true)

            Spacer()
        }
        .padding(12)
        .background(DesignSystem.Colors.destructive.opacity(colorScheme == .dark ? 0.14 : 0.08))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(DesignSystem.Colors.destructive.opacity(colorScheme == .dark ? 0.24 : 0.14), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var batchResultsView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Batch results")
                .typography(.body).fontWeight(.semibold)

            ForEach(aiViewModel.batchResults) { result in
                batchResultRow(result)
            }
        }
        .padding(14)
        .background(DesignSystem.Colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(DesignSystem.Colors.line, lineWidth: 1)
        )
    }

    private func batchResultRow(_ result: AIParsingViewModel.BatchParseResult) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: batchIcon(for: result))
                .foregroundColor(batchColor(for: result))
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(result.url)
                    .typography(.caption).fontWeight(.medium)
                    .lineLimit(1)

                Text(batchSubtitle(for: result))
                    .typography(.caption)
                    .foregroundColor(DesignSystem.Colors.ink2)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)

            if case .parsed = result.state {
                Button("Review") {
                    aiViewModel.selectBatchResult(result)
                }
                .buttonStyle(.quiet)
                .controlSize(.small)
            } else if case .needsBrowser = result.state,
                      let url = URL(string: result.url) {
                Button {
                    aiViewModel.browserHandoffURL = result.url
                    aiViewModel.beginBrowserHandoff()
                    openURL(url)
                } label: {
                    Icon(.openExternal, size: 16)
                }
                .buttonStyle(.quiet)
                .controlSize(.small)
            }
        }
    }

    private var providerSummary: String {
        if aiViewModel.parseModel.isEmpty {
            return aiViewModel.parseProvider.rawValue
        }

        return "\(aiViewModel.parseProvider.rawValue) • \(aiViewModel.parseModel)"
    }

    private var parseButtonTitle: String {
        if aiViewModel.isLoading { return "Reading…" }
        return aiViewModel.jobURL.trimmingCharacters(in: .whitespacesAndNewlines).contains("\n") ? "Read all" : "Read"
    }

    private var cannotParse: Bool {
        aiViewModel.jobURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || aiViewModel.isLoading
    }

    private func triggerParse() {
        guard !cannotParse else { return }

        Task {
            await aiViewModel.parseJobURL()
        }
    }

    private func browserImportSummary(_ pending: PendingJobImport) -> String {
        let page = pending.capturedPage
        let title = page.title.isEmpty ? "Captured job page" : page.title
        let company = page.company.isEmpty ? page.url : page.company
        return "\(title) at \(company)"
    }

    private func batchIcon(for result: AIParsingViewModel.BatchParseResult) -> String {
        switch result.state {
        case .pending: return "circle"
        case .parsing: return "hourglass"
        case .parsed: return "checkmark.circle.fill"
        case .needsBrowser: return "safari"
        case .failed: return "xmark.circle.fill"
        }
    }

    private func batchColor(for result: AIParsingViewModel.BatchParseResult) -> Color {
        switch result.state {
        case .pending, .parsing: return DesignSystem.Colors.ink2
        case .parsed: return DesignSystem.Colors.ink
        case .needsBrowser: return DesignSystem.Colors.warning
        case .failed: return DesignSystem.Colors.destructive
        }
    }

    private func batchSubtitle(for result: AIParsingViewModel.BatchParseResult) -> String {
        switch result.state {
        case .pending:
            return "Waiting"
        case .parsing:
            return "Parsing"
        case .parsed(let data):
            return [data.companyName, data.role].filter { !$0.isEmpty }.joined(separator: " • ")
        case .needsBrowser(let message):
            return "Needs browser capture: \(message)"
        case .failed(let message):
            return message
        }
    }

}

