import SwiftUI
import SwiftData
import PipelineKit
#if os(macOS)
import PipelineMCPCore
#endif
#if os(macOS)
import AppKit
#else
import UIKit
#endif

private typealias DS = DesignSystem

/// Settings › Claude: the Mac connector and its setup, the Skill and instructions for other assistants, and what imports changed.
struct ClaudeSettingsView: View {
    @Query private var receipts: [PipelineImportReceipt]

    init() {
        var descriptor = FetchDescriptor<PipelineImportReceipt>(sortBy: [SortDescriptor(\.appliedAt, order: .reverse)])
        descriptor.fetchLimit = 50
        _receipts = Query(descriptor)
    }

    var body: some View {
        SettingsPage(title: "Claude", subtitle: DS.dense(String?.none, mac: "Let Claude and other assistants update Pipeline")) {
            #if os(macOS)
            ClaudeConnectorSection()
            ClaudeSetupSection()
            #endif
            AssistantKitSection()
            RecentImportsSection(receipts: receipts)
        }
    }
}

// MARK: - Clipboard and bundled files

private enum AssistantKit {
    static func url(_ name: String, _ ext: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "AssistantKit")
    }

    static var skillURL: URL? { url("PipelineImportSkill", "zip") }
    static var instructionsURL: URL? { url("assistant-instructions", "md") }

    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

/// A row that copies its text when tapped and reads "Copied" for a moment.
private struct CopyRow: View {
    let title: String
    let subtitle: String
    var available = true
    let text: () -> String?
    @State private var copied = false

    var body: some View {
        Button {
            guard let value = text() else { return }
            AssistantKit.copy(value)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        } label: {
            SettingsRow {
                SettingsLabel(title: title, subtitle: subtitle, dimmed: !available)
                if copied {
                    HStack(spacing: 4) {
                        Icon(.check, size: 14)
                        Text("Copied")
                    }
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                } else if available {
                    Icon(.copy, size: 16).foregroundStyle(DS.Colors.ink3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .accessibilityValue(copied ? "Copied" : "")
    }
}

// MARK: - Skill and instructions

private struct AssistantKitSection: View {
    @State private var exportError: String?

    var body: some View {
        content
            .alert("Couldn't export the Skill", isPresented: Binding(
                get: { exportError != nil },
                set: { if !$0 { exportError = nil } }
            )) {
                Button("OK") {}
            } message: {
                Text(exportError ?? "")
            }
    }

    private var content: some View {
        SettingsSection("Other assistants", footer: "Neither needs the connector. The assistant writes an import, and you paste or open it in Pipeline.") {
            skillRow
            Hairline()
            CopyRow(
                title: "Copy instructions for Gemini or ChatGPT",
                subtitle: AssistantKit.instructionsURL == nil
                    ? "Not in this build"
                    : "Paste them into a Gem or a ChatGPT project so it writes imports Pipeline reads",
                available: AssistantKit.instructionsURL != nil
            ) {
                AssistantKit.instructionsURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            }
        }
    }

    private let skillTitle = "Export Claude Skill…"

    private var skillSubtitle: String {
        AssistantKit.skillURL == nil ? "Not in this build" : "Upload it to claude.ai so Claude writes imports from your email and pages"
    }

    @ViewBuilder
    private var skillRow: some View {
        if let url = AssistantKit.skillURL {
            #if os(macOS)
            Button { exportSkill(url) } label: { skillLabel }
                .buttonStyle(.plain)
            #else
            ShareLink(item: url) { skillLabel }
                .buttonStyle(.plain)
            #endif
        } else {
            SettingsRow { SettingsLabel(title: skillTitle, subtitle: skillSubtitle, dimmed: true) }
        }
    }

    private var skillLabel: some View {
        SettingsRow {
            SettingsLabel(title: skillTitle, subtitle: skillSubtitle)
            Icon(.export, size: 16).foregroundStyle(DS.Colors.ink3)
        }
        .contentShape(Rectangle())
    }

    #if os(macOS)
    private func exportSkill(_ source: URL) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = source.lastPathComponent
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        let fileManager = FileManager.default
        // Copied aside first, so a failed export never leaves the user's existing file deleted.
        let staged = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        do {
            try fileManager.copyItem(at: source, to: staged)
            if fileManager.fileExists(atPath: destination.path) {
                _ = try fileManager.replaceItemAt(destination, withItemAt: staged)
            } else {
                try fileManager.moveItem(at: staged, to: destination)
            }
        } catch {
            try? fileManager.removeItem(at: staged)
            exportError = error.localizedDescription
        }
    }
    #endif
}

// MARK: - Recent changes

private struct RecentImportsSection: View {
    let receipts: [PipelineImportReceipt]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.settingsSheetRoot) private var isSheetRoot

    var body: some View {
        SettingsSection("Recent changes from assistants", footer: receipts.isEmpty ? nil : "The last 50, newest first. Tap one to open its application.") {
            if receipts.isEmpty {
                SettingsRow { SettingsLabel(title: "Nothing yet", subtitle: "Changes an assistant sends to Pipeline show here.") }
            } else {
                ForEach(Array(receipts.enumerated()), id: \.element.id) { index, receipt in
                    if index > 0 { Hairline() }
                    row(receipt)
                }
            }
        }
    }

    private func row(_ receipt: PipelineImportReceipt) -> some View {
        Button { open(receipt) } label: {
            SettingsRow {
                Icon(icon(for: receipt.itemType), size: 18).foregroundStyle(DS.Colors.ink2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(receipt.summary.isEmpty ? "Change" : receipt.summary)
                        .typography(.body)
                        .foregroundStyle(DS.Colors.ink)
                        .lineLimit(2)
                    Text("\(origin(receipt.origin)) · \(receipt.appliedAt.formatted(.dateTime.month().day().hour().minute()))")
                        .typography(.footnote)
                        .foregroundStyle(DS.Colors.ink2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if receipt.applicationID != nil {
                    Icon(.forward, size: 16).foregroundStyle(DS.Colors.ink3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(receipt.applicationID == nil)
        .accessibilityIdentifier("import-receipt")
    }

    private func open(_ receipt: PipelineImportReceipt) {
        guard let applicationID = receipt.applicationID else { return }
        if isSheetRoot { dismiss() }
        NotificationService.shared.handleDeepLinkURL(PipelineDeepLinkService.applicationURL(applicationID: applicationID))
        #if os(macOS)
        let settingsWindow = NSApp.keyWindow
        NSApp.windows.first { $0 !== settingsWindow && $0.isVisible && $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        #endif
    }

    private func origin(_ origin: PipelineImportOrigin) -> String {
        switch origin {
        case .assistant: "From an assistant"
        case .paste: "Pasted"
        case .file: "From a file"
        case .link: "From a link"
        }
    }

    private func icon(for type: PipelineImportItemType) -> AppIcon {
        switch type {
        case .application: .company
        case .status: .next
        case .interview: .scheduled
        case .contact: .profile
        case .activity: .note
        case .followUp: .time
        case .task: .tasks
        case .offer: .offer
        }
    }
}

#if os(macOS)
// MARK: - Connector (Mac)

private struct ClaudeConnectorSection: View {
    @State private var isOn = ClaudeConnectorService.isEnabled
    private var connector: ClaudeConnectorService { .shared }

    var body: some View {
        SettingsSection("Connector", footer: "Off until you turn it on. Only apps on this Mac running as you can connect.") {
            SettingsToggleRow(
                title: "Connect to Claude",
                subtitle: "Lets Claude Desktop, Claude Code and other assistants on this Mac read and update Pipeline",
                isOn: Binding(get: { isOn }, set: { isOn = $0; connector.setEnabled($0) })
            )
            Hairline()
            SettingsValueRow(title: "Status", value: status)
            if isOn, let error = connector.lastError {
                Hairline()
                SettingsRow { SettingsStatusLine(text: error, failed: true) }
            }
        }
    }

    private var status: String {
        if !isOn { return "Off" }
        if connector.isListening { return "Listening" }
        return connector.lastError == nil ? "Starting" : "Not listening"
    }
}

// MARK: - Setup (Mac)

private struct ClaudeSetupSection: View {
    @State private var confirmingInstall = false
    @State private var message: (text: String, failed: Bool)?

    private var helperPath: String { ClaudeConnectorService.helperPath ?? "" }
    private var helperExists: Bool { FileManager.default.isExecutableFile(atPath: helperPath) }

    var body: some View {
        SettingsSection("Set up", footer: helperExists ? nil : "The connector is missing from this copy of Pipeline, so these will not work yet.") {
            SettingsActionRow(
                title: "Install in Claude Desktop…",
                subtitle: "Claude Desktop shows its install screen. Click Install there.",
                kind: .plain
            ) { confirmingInstall = true }
            if let message {
                Hairline()
                SettingsRow { SettingsStatusLine(text: message.text, failed: message.failed) }
            }
            Hairline()
            CopyRow(title: "Copy for Claude Desktop", subtitle: "Or paste into Claude › Settings › Developer › Edit Config") { mcpServersJSON }
            Hairline()
            CopyRow(title: "Copy for Claude Code", subtitle: "Run it once in Terminal") { "claude mcp add --scope user pipeline -- \"\(helperPath)\"" }
            Hairline()
            CopyRow(title: "Copy for Codex", subtitle: "Run it once in Terminal") { "codex mcp add pipeline -- \"\(helperPath)\"" }
            Hairline()
            CopyRow(title: "Copy for Gemini CLI", subtitle: "Paste into ~/.gemini/settings.json") { mcpServersJSON }
        }
        .alert("Install in Claude Desktop", isPresented: $confirmingInstall) {
            Button("Continue") { installInClaudeDesktop() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Claude Desktop will warn that extensions can reach everything on your computer. That is its notice for every extension it hasn't reviewed. Pipeline's only starts Pipeline's helper, which is sandboxed: it can reach Pipeline and nothing else.")
        }
    }

    /// The `mcpServers` entry Claude Desktop and Gemini CLI both read.
    private var mcpServersJSON: String {
        let object = ["mcpServers": ["pipeline": ["command": helperPath]]]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private func installInClaudeDesktop() {
        message = nil
        guard let claude = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") else {
            message = ("Claude Desktop isn't installed on this Mac. Get it from claude.ai/download, then try again.", true)
            return
        }
        let bundle = Bundle.main
        let data = ClaudeDesktopExtension.archive(
            helperPath: helperPath,
            appVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
            appBuild: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0",
            icon: Self.appIconPNG()
        )
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(ClaudeDesktopExtension.fileName)
        do {
            try data.write(to: file, options: .atomic)
        } catch {
            message = ("Couldn't prepare the extension: \(error.localizedDescription)", true)
            return
        }
        NSWorkspace.shared.open([file], withApplicationAt: claude, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            Task { @MainActor in
                message = error.map { ("Couldn't open Claude Desktop: \($0.localizedDescription)", true) }
                    ?? ("Opened in Claude Desktop. Click Install there; installing again updates it.", false)
            }
        }
    }

    private static func appIconPNG() -> Data? {
        let size = NSSize(width: 512, height: 512)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 512, pixelsHigh: 512, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSApp.applicationIconImage.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
#endif
