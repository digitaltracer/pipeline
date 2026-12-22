import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// AI provider pane: provider, model, a new key tested before it is added, and the saved keys in fallback order.
struct AIProviderSettingsView: View {
    @Bindable var viewModel: SettingsViewModel
    @State private var keys = APIKeyDraft()
    @State private var savedKeys: [String] = []
    @State private var keyCounts: [AIProvider: Int] = [:]

    private var provider: AIProvider { viewModel.selectedAIProvider }

    var body: some View {
        SettingsPage(title: "AI provider", subtitle: DS.dense(String?.none, mac: "Provider, model and API key")) {
            AIProviderChoice(viewModel: viewModel, keyCounts: keyCounts)
            AIModelSection(viewModel: viewModel)
            AIKeyEntrySection(viewModel: viewModel, draft: $keys, onAdded: reloadKeys)
            AISavedKeysSection(provider: provider, keys: savedKeys, move: moveKey, remove: removeKey)
            AIProviderAbout(provider: provider)
        }
        .onAppear {
            reloadKeys()
            Task { await viewModel.refreshModelsIfNeeded(for: provider) }
        }
        .onChange(of: viewModel.selectedAIProvider) { _, newProvider in
            keys = APIKeyDraft()
            reloadKeys()
            if let firstModel = viewModel.availableModels(for: newProvider).first {
                viewModel.selectedAIModel = firstModel
            }
            Task { await viewModel.refreshModelsIfNeeded(for: newProvider) }
        }
        .onChange(of: viewModel.customAIDomain) { _, _ in keys.invalidate() }
    }

    private func reloadKeys() {
        savedKeys = (try? viewModel.apiKeys(for: provider)) ?? []
        var counts: [AIProvider: Int] = [:]
        for item in AIProvider.allCases {
            counts[item] = (try? viewModel.apiKeys(for: item).count) ?? 0
        }
        keyCounts = counts
    }

    private func moveKey(from source: Int, to destination: Int) {
        guard savedKeys.indices.contains(source), savedKeys.indices.contains(destination), source != destination else { return }
        var reordered = savedKeys
        reordered.insert(reordered.remove(at: source), at: destination)
        persist(reordered, failure: "Could not reorder API keys")
    }

    private func removeKey(at index: Int) {
        guard savedKeys.indices.contains(index) else { return }
        var remaining = savedKeys
        remaining.remove(at: index)
        persist(remaining, failure: "Could not remove API key")
    }

    private func persist(_ ordered: [String], failure: String) {
        do {
            try viewModel.setAPIKeys(ordered, for: provider)
            keys.error = nil
        } catch {
            keys.error = "\(failure): \(error.localizedDescription)"
        }
        reloadKeys()
    }
}

/// The key being typed and what its test found.
struct APIKeyDraft {
    var text = ""
    var isVisible = false
    var isTesting = false
    var isSaving = false
    var testPassed = false
    var justAdded = false
    var error: String?
    var validatedModels: [String] = []
    var validatedFingerprint: String?

    var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    func isValidated(for provider: AIProvider) -> Bool {
        !trimmed.isEmpty && validatedFingerprint == "\(provider.providerID)|\(trimmed)" && !validatedModels.isEmpty
    }

    mutating func invalidate() {
        validatedModels = []
        validatedFingerprint = nil
        testPassed = false
        error = nil
    }
}

// MARK: - Provider

private struct AIProviderChoice: View {
    @Bindable var viewModel: SettingsViewModel
    let keyCounts: [AIProvider: Int]

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text("Provider").typography(.section).foregroundStyle(DS.Colors.ink3)
            HStack(spacing: 10) {
                ForEach(AIProvider.allCases) { provider in
                    Button { viewModel.selectedAIProvider = provider } label: {
                        MacProviderCard(provider: provider, status: status(for: provider), isOn: viewModel.selectedAIProvider == provider)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(viewModel.selectedAIProvider == provider ? .isSelected : [])
                }
            }
            // Cards share the tallest card's height when a name wraps.
            .fixedSize(horizontal: false, vertical: true)
            if viewModel.selectedAIProvider == .custom {
                AICustomDomainField(viewModel: viewModel).padding(.top, 4)
            }
        }
        #else
        SettingsSection("Provider", footer: viewModel.selectedAIProvider == .custom ? nil : "A domain is only asked for when you choose Custom. Requests go there over https.") {
            ForEach(AIProvider.allCases) { provider in
                Button { viewModel.selectedAIProvider = provider } label: {
                    SettingsRow {
                        CheckCircle(isOn: viewModel.selectedAIProvider == provider)
                        Text(provider.rawValue)
                            .typography(.body)
                            .fontWeight(viewModel.selectedAIProvider == provider ? .semibold : .regular)
                            .foregroundStyle(DS.Colors.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(status(for: provider)).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(viewModel.selectedAIProvider == provider ? [.isButton, .isSelected] : .isButton)
                Hairline()
            }
            if viewModel.selectedAIProvider == .custom {
                SettingsFieldBlock(label: "Custom domain") { AICustomDomainField(viewModel: viewModel) }
            } else {
                SettingsRow {
                    SettingsLabel(title: "Custom domain", dimmed: true)
                    Text("Not used").typography(.footnote).foregroundStyle(DS.Colors.ink3)
                }
            }
        }
        #endif
    }

    private func status(for provider: AIProvider) -> String {
        let count = keyCounts[provider] ?? 0
        if count == 0 { return provider == .custom && DS.dense(false, mac: true) ? "Your own https domain" : "No key" }
        return count == 1 ? "1 key saved" : "\(count) keys saved"
    }
}

#if os(macOS)
private struct MacProviderCard: View {
    let provider: AIProvider
    let status: String
    let isOn: Bool

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(provider.rawValue).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                Text(status).typography(.caption).foregroundStyle(DS.Colors.ink2).lineLimit(1)
            }
            Spacer(minLength: 4)
            CheckCircle(isOn: isOn).scaleEffect(0.8).frame(width: 20, height: 20)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 58, maxHeight: .infinity, alignment: .topLeading)
        .background(DS.Colors.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isOn ? DS.Colors.ink : DS.Colors.line2, lineWidth: isOn ? 2 : 1)
        )
        .contentShape(Rectangle())
    }
}
#endif

/// Domain for the Custom provider, with where requests will go.
private struct AICustomDomainField: View {
    @Bindable var viewModel: SettingsViewModel

    private var trimmed: String { viewModel.customAIDomain.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            TextField("", text: $viewModel.customAIDomain, prompt: Text(verbatim: "example.com/llm").foregroundColor(DS.Colors.ink3))
                .textFieldStyle(.plain)
                .typography(.body)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                #endif
                .padding(.horizontal, DS.Spacing.ms)
                .frame(minHeight: DS.dense(44, mac: 30))
                .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
            if trimmed.isEmpty {
                Text("Type the host or path of a service that speaks the OpenAI chat API.")
                    .typography(.caption).foregroundStyle(DS.Colors.ink3)
            } else if let base = AICustomEndpoint.normalizedBase(trimmed) {
                Text(verbatim: "Requests go to \(base)").typography(.caption).foregroundStyle(DS.Colors.ink3)
            } else {
                Text("Enter an https address. Plain http is not supported.")
                    .typography(.caption).foregroundStyle(DS.Colors.destructive)
            }
        }
    }
}

// MARK: - Model

private struct AIModelSection: View {
    @Bindable var viewModel: SettingsViewModel

    private var provider: AIProvider { viewModel.selectedAIProvider }

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text("Model").typography(.section).foregroundStyle(DS.Colors.ink3)
            HStack(spacing: DS.Spacing.sm) {
                Picker("Model", selection: $viewModel.selectedAIModel) { modelOptions }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 280)
                refreshButton
                updatedLine
            }
            chosenModelProblem
            refreshError
        }
        #else
        SettingsSection("Model") {
            SettingsRow {
                Text("Model").typography(.body).foregroundStyle(DS.Colors.ink).frame(maxWidth: .infinity, alignment: .leading)
                ChipMenu(title: viewModel.selectedAIModel.isEmpty ? "Choose a model" : viewModel.selectedAIModel, accessibilityLabel: "Model: \(viewModel.selectedAIModel)") {
                    Picker("Model", selection: $viewModel.selectedAIModel) { modelOptions }
                }
            }
            if viewModel.chosenModelProblem != nil {
                chosenModelProblem.padding(.horizontal, DS.Spacing.md).padding(.bottom, DS.Spacing.ms)
            }
            Hairline()
            SettingsRow {
                updatedLine.frame(maxWidth: .infinity, alignment: .leading)
                refreshButton
            }
            if viewModel.modelRefreshError(for: provider) != nil {
                refreshError.padding(.horizontal, DS.Spacing.md).padding(.bottom, DS.Spacing.ms)
            }
        }
        #endif
    }

    @ViewBuilder
    private var chosenModelProblem: some View {
        if let problem = viewModel.chosenModelProblem {
            ApplicationStateLine(text: problem, tone: .warning)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var modelOptions: some View {
        ForEach(viewModel.availableModels(for: provider), id: \.self) { model in
            Text(model).tag(model)
        }
    }

    private var refreshButton: some View {
        Button {
            Task { await viewModel.refreshModels(for: provider, force: true) }
        } label: {
            HStack(spacing: 6) {
                if viewModel.isRefreshingModels(for: provider) {
                    ProgressView().controlSize(.small)
                } else {
                    Icon(.refresh, size: 14)
                }
                Text("Refresh models")
            }
        }
        .buttonStyle(.quiet)
        .controlSize(.small)
        .disabled(!viewModel.hasAPIKey(for: provider) || viewModel.isRefreshingModels(for: provider))
    }

    private var updatedLine: some View {
        Group {
            if let refreshedAt = viewModel.lastModelRefreshDate(for: provider) {
                Text("List updated \(refreshedAt.formatted(.relative(presentation: .named)))")
            } else {
                Text("Using the built-in list")
            }
        }
        .typography(.footnote)
        .foregroundStyle(DS.Colors.ink2)
    }

    @ViewBuilder
    private var refreshError: some View {
        if let message = viewModel.modelRefreshError(for: provider) {
            SettingsStatusLine(text: message, failed: true)
        }
    }
}

// MARK: - New key

private struct AIKeyEntrySection: View {
    @Bindable var viewModel: SettingsViewModel
    @Binding var draft: APIKeyDraft
    let onAdded: () -> Void
    @State private var resetTask: Task<Void, Never>?

    private var provider: AIProvider { viewModel.selectedAIProvider }

    var body: some View {
        content
            .onChange(of: draft.text) { _, _ in
                draft.invalidate()
                draft.justAdded = false
            }
            .onDisappear { resetTask?.cancel() }
    }

    @ViewBuilder
    private var content: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.sm) {
                Text("API key").typography(.section).foregroundStyle(DS.Colors.ink3)
                Text("Stored in your system Keychain.").typography(.caption).foregroundStyle(DS.Colors.ink3)
            }
            HStack(spacing: DS.Spacing.sm) {
                keyField
                testButton
                addButton
            }
            statusLines
        }
        #else
        SettingsSection("API key", footer: "Keys are stored in your system Keychain.") {
            VStack(alignment: .leading, spacing: 10) {
                Text("New key for \(provider.rawValue)").typography(.caption).foregroundStyle(DS.Colors.ink3)
                keyField
                HStack(spacing: 10) {
                    testButton.frame(maxWidth: .infinity)
                    addButton.frame(maxWidth: .infinity)
                }
                statusLines
            }
            .padding(.top, 14)
            .padding(.horizontal, DS.Spacing.md)
            .padding(.bottom, DS.Spacing.md)
        }
        #endif
    }

    private var keyField: some View {
        HStack(spacing: DS.Spacing.sm) {
            Icon(.apiKey, size: 16).foregroundStyle(DS.Colors.ink3)
            Group {
                let prompt = Text(DS.dense("Paste a key", mac: "Paste another \(provider.rawValue) key")).foregroundColor(DS.Colors.ink3)
                if draft.isVisible {
                    TextField("", text: $draft.text, prompt: prompt)
                } else {
                    SecureField("", text: $draft.text, prompt: prompt)
                }
            }
            .textFieldStyle(.plain)
            .font(.system(.body, design: .monospaced))
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .accessibilityLabel("New key for \(provider.rawValue)")
            Button { draft.isVisible.toggle() } label: {
                Icon(.view, size: DS.dense(20, mac: 15)).foregroundStyle(DS.Colors.ink2)
                    .frame(width: DS.dense(44, mac: 24), height: DS.dense(44, mac: 24))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(draft.isVisible ? "Hide key" : "Show key")
        }
        .padding(.leading, DS.Spacing.ms)
        .frame(minHeight: DS.dense(44, mac: 30))
        .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
    }

    private var testButton: some View {
        Button(action: test) {
            Text(draft.isTesting ? "Testing…" : "Test connection").lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: DS.dense(CGFloat?.some(.infinity), mac: nil))
        }
        .buttonStyle(.quiet)
        .controlSize(DS.dense(ControlSize.large, mac: .regular))
        .disabled(draft.trimmed.isEmpty || draft.isTesting || draft.isSaving)
    }

    private var addButton: some View {
        Button(action: add) {
            Text(draft.isSaving ? "Adding…" : "Add key").frame(maxWidth: DS.dense(CGFloat?.some(.infinity), mac: nil))
        }
        .buttonStyle(DS.dense(PipelineButtonStyle.ink, mac: PipelineButtonStyle.quiet))
        .controlSize(DS.dense(ControlSize.large, mac: .regular))
        .disabled(!draft.isValidated(for: provider) || draft.isTesting || draft.isSaving)
    }

    @ViewBuilder
    private var statusLines: some View {
        if draft.testPassed {
            SettingsStatusLine(text: "Connection works. You can add this key now.")
        }
        if draft.justAdded {
            SettingsStatusLine(text: "Key added.")
        }
        if let error = draft.error {
            SettingsStatusLine(text: error, failed: true)
        }
        if !draft.testPassed && !draft.justAdded && draft.error == nil && !viewModel.hasAPIKey(for: provider) {
            ApplicationStateLine(text: "No API key for \(provider.rawValue) yet. AI features stay off until one is added.", tone: .warning)
        }
    }

    private func test() {
        guard !draft.isTesting else { return }
        let candidate = draft.text
        let current = provider
        Task { @MainActor in
            draft.isTesting = true
            draft.invalidate()
            draft.justAdded = false
            do {
                let models = try await viewModel.validateAPIKeyConnection(candidate, for: current)
                draft.validatedModels = models
                draft.validatedFingerprint = "\(current.providerID)|\(candidate.trimmingCharacters(in: .whitespacesAndNewlines))"
                draft.testPassed = true
            } catch {
                draft.error = "Connection failed: \(error.localizedDescription)"
            }
            draft.isTesting = false
        }
    }

    private func add() {
        guard !draft.isSaving, draft.isValidated(for: provider) else { return }
        let candidate = draft.text
        let models = draft.validatedModels
        let current = provider
        draft.isSaving = true
        do {
            try viewModel.saveValidatedAPIKey(candidate, models: models, for: current)
            draft = APIKeyDraft()
            draft.justAdded = true
            onAdded()
            resetTask?.cancel()
            resetTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                draft.justAdded = false
            }
        } catch {
            draft.error = "Could not save API key: \(error.localizedDescription)"
            draft.isSaving = false
        }
    }
}

// MARK: - Saved keys

private struct AISavedKeysSection: View {
    let provider: AIProvider
    let keys: [String]
    let move: (Int, Int) -> Void
    let remove: (Int) -> Void

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.sm) {
                Text("Saved keys").typography(.section).foregroundStyle(DS.Colors.ink3)
                Text("Used from the top. If the first key fails, the next one is tried.").typography(.caption).foregroundStyle(DS.Colors.ink3)
            }
            VStack(spacing: 0) {
                Hairline()
                if keys.isEmpty {
                    emptyLine.padding(.vertical, 10)
                    Hairline()
                }
                ForEach(Array(keys.enumerated()), id: \.offset) { index, key in
                    row(index: index, key: key)
                    Hairline()
                }
            }
        }
        #else
        SettingsSection("Saved keys", footer: keys.isEmpty ? nil : "Keys are tried from the top. The first is primary, and the next is used if it fails.") {
            if keys.isEmpty {
                SettingsRow { emptyLine }
            }
            ForEach(Array(keys.enumerated()), id: \.offset) { index, key in
                if index > 0 { Hairline() }
                row(index: index, key: key)
            }
        }
        #endif
    }

    private var emptyLine: some View {
        Text("No keys saved yet for \(provider.rawValue).")
            .typography(.footnote)
            .foregroundStyle(DS.Colors.ink2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(index: Int, key: String) -> some View {
        SettingsRow {
            Text("\(index + 1)").typography(.body).monospacedDigit().foregroundStyle(DS.Colors.ink2).frame(minWidth: 16)
            #if os(macOS)
            Text("Key ending \(ending(of: key))").font(.system(size: 12.5, design: .monospaced)).foregroundStyle(DS.Colors.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            if index == 0 {
                Text("Primary").typography(.caption).fontWeight(.semibold).foregroundStyle(DS.Colors.onInk)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(DS.Colors.ink, in: Capsule())
            } else {
                Button("Make primary") { move(index, 0) }.buttonStyle(.quiet).controlSize(.small)
            }
            #else
            VStack(alignment: .leading, spacing: 2) {
                Text("Key ending \(ending(of: key))").typography(.headline).foregroundStyle(DS.Colors.ink)
                Text(index == 0 ? "Primary" : "Fallback").typography(.footnote).foregroundStyle(DS.Colors.ink2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            #endif
            orderControl(index: index)
            Button { remove(index) } label: {
                Icon(.delete, size: DS.dense(20, mac: 14))
                    .foregroundStyle(DS.dense(DS.Colors.ink, mac: DS.Colors.destructive))
                    .frame(width: DS.dense(44, mac: 24), height: DS.dense(44, mac: 24))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove key ending \(ending(of: key))")
        }
    }

    private func orderControl(index: Int) -> some View {
        HStack(spacing: 0) {
            orderButton(up: true, index: index).disabled(index == 0)
            orderButton(up: false, index: index).disabled(index == keys.count - 1)
        }
        .background(DS.dense(DS.Colors.inset, mac: Color.clear), in: Capsule())
    }

    private func orderButton(up: Bool, index: Int) -> some View {
        Button { move(index, up ? index - 1 : index + 1) } label: {
            Icon(.expand, size: DS.dense(18, mac: 13))
                .rotationEffect(.degrees(up ? 180 : 0))
                .foregroundStyle(DS.Colors.ink)
                .frame(width: DS.dense(36, mac: 22), height: DS.dense(36, mac: 22))
                .contentShape(Rectangle())
        }
        .buttonStyle(DimWhenDisabled())
        .accessibilityLabel(up ? "Move up" : "Move down")
    }

    private func ending(of key: String) -> String {
        String(key.trimmingCharacters(in: .whitespacesAndNewlines).suffix(4))
    }
}

private struct DimWhenDisabled: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.3)
    }
}

// MARK: - About

private struct AIProviderAbout: View {
    let provider: AIProvider

    var body: some View {
        let descriptor = provider.descriptor
        if !descriptor.aboutText.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("About \(provider.rawValue)").typography(.section).foregroundStyle(DS.Colors.ink3)
                Text(descriptor.aboutText).typography(.caption).foregroundStyle(DS.Colors.ink3).fixedSize(horizontal: false, vertical: true)
                if let url = URL(string: descriptor.apiKeyURL), !descriptor.apiKeyURL.isEmpty {
                    Link("Get an API key", destination: url).typography(.caption).foregroundStyle(DS.Colors.ink).underline()
                }
            }
            .padding(.horizontal, DS.dense(4, mac: 0))
        }
    }
}
