import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// Privacy and sync: app lock, iCloud sync and the privacy policy; on iPhone it also holds what About held.
struct PrivacySettingsView: View {
    @Bindable var viewModel: SettingsViewModel
    var onReplayOnboarding: (() -> Void)?
    var onboardingGuidanceMuted: Binding<Bool>?
    @Environment(AppLockCoordinator.self) private var appLockCoordinator
    @State private var showingPolicy = false

    var body: some View {
        SettingsPage(title: "Privacy and sync", subtitle: DS.dense(String?.none, mac: "App lock, iCloud sync and the privacy policy")) {
            appLockSection
            CloudSyncSection(viewModel: viewModel)
            SettingsSection("Privacy") {
                #if os(iOS)
                NavigationLink { PrivacyPolicyView() } label: { policyRow }
                    .buttonStyle(.plain)
                #else
                Button { showingPolicy = true } label: { policyRow }
                    .buttonStyle(.plain)
                #endif
            }
            #if os(iOS)
            AboutRows(onReplayOnboarding: onReplayOnboarding, onboardingGuidanceMuted: onboardingGuidanceMuted)
            #endif
        }
        .task { appLockCoordinator.refreshAvailability() }
        .alert("App lock", isPresented: errorAlertBinding) {
            Button("OK", role: .cancel) { appLockCoordinator.dismissError() }
        } message: {
            Text(appLockCoordinator.errorMessage ?? "")
        }
        #if os(macOS)
        .sheet(isPresented: $showingPolicy) {
            VStack(spacing: 0) {
                PrivacyPolicyView().frame(minWidth: 560, minHeight: 520)
                Hairline()
                HStack {
                    Spacer()
                    Button("Done") { showingPolicy = false }.buttonStyle(.ink).keyboardShortcut(.defaultAction)
                }
                .padding(14)
            }
        }
        #endif
    }

    private var appLockSection: some View {
        let availability = appLockCoordinator.availability
        return VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            SettingsSection("App lock") {
                SettingsToggleRow(title: DS.dense("Require Face ID or passcode", mac: "Require Touch ID or password"), isOn: appLockBinding)
            }
            if availability.isAvailable {
                SettingsFootnote("Pipeline locks as soon as you leave the app. \(availability.supportSummary)")
            } else {
                SettingsFootnote(availability.supportSummary, tone: .warning)
            }
        }
    }

    private var policyRow: some View {
        SettingsRow {
            SettingsLabel(title: "Privacy policy", subtitle: "Kept in the app, so it opens offline")
            Icon(.forward, size: 16).foregroundStyle(DS.Colors.ink3)
        }
        .contentShape(Rectangle())
    }

    private var appLockBinding: Binding<Bool> {
        Binding(
            get: { viewModel.appLockEnabled },
            set: { isEnabled in Task { await appLockCoordinator.setAppLockEnabled(isEnabled) } }
        )
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(
            get: { appLockCoordinator.errorMessage != nil },
            set: { isPresented in if !isPresented { appLockCoordinator.dismissError() } }
        )
    }
}

private struct CloudSyncSection: View {
    @Bindable var viewModel: SettingsViewModel

    private var status: String {
        guard viewModel.cloudSyncEnabledAtLaunch else { return "Stored on this device only" }
        switch CloudSyncMonitor.shared.state {
        case .waiting: return "Waiting for iCloud"
        case .synced(let date): return "Synced \(date.formatted(.relative(presentation: .named)))"
        case .failing: return "Not syncing"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            SettingsSection("iCloud sync") {
                SettingsToggleRow(title: "Sync with iCloud", isOn: $viewModel.cloudSyncEnabled)
                    .disabled(!viewModel.cloudSyncSupported)
                Hairline()
                SettingsValueRow(title: "Status", value: status)
            }
            if viewModel.cloudSyncEnabledAtLaunch, case .failing(let message, let detail) = CloudSyncMonitor.shared.state {
                VStack(alignment: .leading, spacing: 6) {
                    ApplicationStateLine(text: message, tone: .warning)
                    Text(detail)
                        .typography(.caption)
                        .foregroundStyle(DS.Colors.ink3)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 4)
            }
            if !viewModel.cloudSyncSupported {
                SettingsFootnote("iCloud sync is unavailable in this build.", tone: .warning)
            } else {
                SettingsFootnote("Applications sync through your iCloud account. A change here takes effect after you restart Pipeline.")
            }
            if viewModel.cloudSyncNeedsRestart {
                ApplicationStateLine(
                    text: viewModel.cloudSyncEnabled ? "Restart Pipeline to turn sync on." : "Restart Pipeline to turn sync off. Existing data is not deleted.",
                    tone: .warning
                )
                .padding(.horizontal, 4)
            }
            if viewModel.cloudSyncFailedToStartAtLaunch, let startupError = viewModel.cloudSyncStartupError {
                VStack(alignment: .leading, spacing: 6) {
                    ApplicationStateLine(text: "Pipeline could not start iCloud sync on this launch, so it is storing data on this device.", tone: .warning)
                    Text(startupError)
                        .typography(.caption)
                        .foregroundStyle(DS.Colors.ink3)
                        .textSelection(.enabled)
                    SettingsFootnote("Your sync choice is kept. Check the iCloud capability, CloudKit container, signing profile and iCloud account, then restart.")
                }
                .padding(.horizontal, 4)
            }
        }
    }
}

/// Replay the tour, setup guidance, report an issue and the version.
struct AboutRows: View {
    var onReplayOnboarding: (() -> Void)?
    var onboardingGuidanceMuted: Binding<Bool>?
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            SettingsSection("About") {
                if let onReplayOnboarding {
                    SettingsActionRow(title: "Replay the guided tour", action: onReplayOnboarding)
                    Hairline()
                }
                if let onboardingGuidanceMuted {
                    SettingsToggleRow(title: "Hide setup guidance", subtitle: DS.dense(String?.none, mac: "Mutes the setup cards until you turn them back on"), isOn: onboardingGuidanceMuted)
                    Hairline()
                }
                if let supportURL = URL(string: Constants.URLs.support) {
                    SettingsActionRow(title: "Report an issue", kind: .external) { openURL(supportURL) }
                }
            }
            SettingsFootnote("Pipeline \(Constants.App.version) · build \(Constants.App.build)")
        }
    }
}

#if os(macOS)
struct AboutSettingsView: View {
    var onReplayOnboarding: (() -> Void)?
    var onboardingGuidanceMuted: Binding<Bool>?

    var body: some View {
        SettingsPage(title: "About", subtitle: "Getting started, support and version") {
            AboutRows(onReplayOnboarding: onReplayOnboarding, onboardingGuidanceMuted: onboardingGuidanceMuted)
        }
    }
}
#endif

struct PrivacyPolicyView: View {
    @Environment(\.colorScheme) private var colorScheme
    private let document = PrivacyPolicyDocument.load()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch document {
                case .success(let content):
                    privacyPolicyContent(content)
                case .failure(let error):
                    Text(errorMessage(for: error))
                        .foregroundStyle(DesignSystem.Colors.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DesignSystem.Colors.ground)
        .navigationTitle("Privacy policy")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    @ViewBuilder
    private func privacyPolicyContent(_ document: PrivacyPolicyDocument.Content) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            if let updatedAt = document.lastUpdated {
                HStack(spacing: 8) {
                    Icon(.scheduled, size: 16)
                        .foregroundStyle(DesignSystem.Colors.ink)
                    Text(updatedAt)
                        .typography(.body).fontWeight(.medium)
                        .foregroundStyle(DesignSystem.Colors.ink2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    Capsule(style: .continuous)
                        .fill(DesignSystem.Colors.inset)
                )
            }

            ForEach(Array(document.sections.enumerated()), id: \.offset) { _, section in
                VStack(alignment: .leading, spacing: 12) {
                    Text(section.title)
                        .typography(.headline).fontWeight(.semibold)
                        .foregroundStyle(.primary)

                    ForEach(Array(section.blocks.enumerated()), id: \.offset) { _, block in
                        switch block {
                        case .paragraph(let text):
                            Text(text)
                                .typography(.body)
                                .foregroundStyle(DesignSystem.Colors.ink2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)

                        case .bulletList(let items):
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(items, id: \.self) { item in
                                    HStack(alignment: .top, spacing: 10) {
                                        Circle()
                                            .fill(DesignSystem.Colors.ink)
                                            .frame(width: 6, height: 6)
                                            .padding(.top, 7)

                                        Text(item)
                                            .typography(.body)
                                            .foregroundStyle(DesignSystem.Colors.ink2)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                            .padding(16)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(DesignSystem.Colors.inset)
                            )
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func errorMessage(for error: PrivacyPolicyDocument.LoadError) -> String {
        switch error {
        case .missingDocument:
            return "Pipeline could not load the bundled privacy policy."
        case .unreadableDocument:
            return "Pipeline could not read the bundled privacy policy."
        }
    }
}

private enum PrivacyPolicyDocument {
    struct Content {
        let lastUpdated: String?
        let sections: [Section]
    }

    struct Section {
        let title: String
        let blocks: [Block]
    }

    enum Block {
        case paragraph(String)
        case bulletList([String])
    }

    enum LoadError: Error {
        case missingDocument
        case unreadableDocument
    }

    static func load() -> Result<Content, LoadError> {
        guard let url = Bundle.main.url(forResource: "PrivacyPolicy", withExtension: "md") else {
            return .failure(.missingDocument)
        }

        do {
            let markdown = try String(contentsOf: url, encoding: .utf8)
            return .success(parse(markdown))
        } catch {
            return .failure(.unreadableDocument)
        }
    }

    private static func parse(_ markdown: String) -> Content {
        let lines = markdown.components(separatedBy: .newlines)
        var lastUpdated: String?
        var sections: [Section] = []
        var currentTitle: String?
        var currentBlocks: [Block] = []
        var paragraphLines: [String] = []
        var bulletItems: [String] = []

        func flushParagraph() {
            guard !paragraphLines.isEmpty else { return }
            let text = paragraphLines.joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                currentBlocks.append(.paragraph(text))
            }
            paragraphLines.removeAll()
        }

        func flushBullets() {
            guard !bulletItems.isEmpty else { return }
            currentBlocks.append(.bulletList(bulletItems))
            bulletItems.removeAll()
        }

        func flushSection() {
            flushParagraph()
            flushBullets()
            guard let currentTitle else { return }
            sections.append(Section(title: currentTitle, blocks: currentBlocks))
            currentBlocks.removeAll()
        }

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)

            if line.isEmpty {
                flushParagraph()
                flushBullets()
                continue
            }

            if line.hasPrefix("# ") {
                continue
            }

            if line.hasPrefix("Last updated:") {
                lastUpdated = String(line.dropFirst("Last updated:".count)).trimmingCharacters(in: .whitespaces)
                continue
            }

            if line.hasPrefix("## ") {
                flushSection()
                currentTitle = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                continue
            }

            if line.hasPrefix("- ") {
                flushParagraph()
                bulletItems.append(String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces))
                continue
            }

            flushBullets()
            paragraphLines.append(line)
        }

        flushSection()

        return Content(lastUpdated: lastUpdated, sections: sections)
    }
}
