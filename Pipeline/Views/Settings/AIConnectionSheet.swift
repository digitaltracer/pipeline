import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// Adds a key, or edits one. The key is checked as soon as it is pasted, by asking which models it offers.
struct AIConnectionSheet: View {
    @Bindable var viewModel: SettingsViewModel
    let editing: AIConnection?
    @State private var provider: AIProvider
    @State private var name: String
    @State private var address: String
    @State private var key = ""
    @State private var showsKey = false
    @State private var check = Check.waiting
    @State private var model = ""
    @State private var saveError: String?
    @Environment(\.dismiss) private var dismiss

    private enum Check: Equatable {
        case waiting, checking, works([String]), failed(String)
    }

    init(viewModel: SettingsViewModel, provider: AIProvider?) {
        self.viewModel = viewModel
        editing = nil
        _provider = State(initialValue: provider ?? .openAI)
        _name = State(initialValue: "")
        _address = State(initialValue: "")
    }

    init(viewModel: SettingsViewModel, editing: AIConnection) {
        self.viewModel = viewModel
        self.editing = editing
        _provider = State(initialValue: editing.provider)
        _name = State(initialValue: editing.name)
        _address = State(initialValue: editing.address)
    }

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedAddress: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var usualName: String { provider == .custom ? AISetupStore.name(forAddress: trimmedAddress) : provider.rawValue }
    private var isFirstKey: Bool { editing == nil && viewModel.aiSetup.connections.isEmpty }
    private var models: [String] { if case .works(let models) = check { models } else { [] } }

    /// An edit that only renames needs no check.
    private var needsCheck: Bool {
        guard let editing else { return true }
        return !trimmedKey.isEmpty || trimmedAddress != editing.address
    }

    private var canSave: Bool { needsCheck ? !models.isEmpty : !name.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        FormPage {
            if editing == nil {
                SegmentedControl(selection: $provider, options: AIProvider.allCases.map { ($0, $0 == .gemini ? "Gemini" : $0.rawValue) })
            }
            FormCard(note: provider == .custom ? addressNote : nil) {
                FormField(label: "Name", prompt: usualName, text: $name)
                if provider == .custom {
                    Hairline()
                    FormField(label: "Address", prompt: "example.com/llm", text: $address, kind: .url, identifier: "ai-address")
                }
                Hairline()
                keyRow
                if isFirstKey, !models.isEmpty {
                    Hairline()
                    FormMenu(label: "Model for every job", selection: $model, options: models.map { ($0, $0) })
                }
            }
            status
        }
        .sheetFrame(
            editing == nil ? "Add provider" : "Edit \(editing?.name ?? "")",
            action: SheetAction(title: editing == nil ? "Add" : "Save", isEnabled: canSave, isBusy: check == .checking, run: save)
        )
        #if os(macOS)
        .frame(width: 500, height: 430)
        #endif
        .onChange(of: provider) { _, _ in key = "" }
        .task(id: [provider.providerID, trimmedAddress, trimmedKey]) { await checkKey() }
    }

    private var addressNote: String {
        if trimmedAddress.isEmpty { return "The host or path of a service that speaks the OpenAI chat API." }
        guard let base = AICustomEndpoint.normalizedBase(trimmedAddress) else { return "Enter an https address. Plain http is not supported." }
        return "Requests go to \(base)"
    }

    private var keyRow: some View {
        HStack(spacing: DS.Spacing.ms) {
            Text(editing == nil ? "API key" : "New key").typography(.footnote).foregroundStyle(DS.Colors.ink2)
                .frame(width: DS.dense(104, mac: 120), alignment: .leading)
            Group {
                let prompt = Text(verbatim: editing.map { "Keep the one ending \($0.keyEnding)" } ?? "Paste a key").foregroundColor(DS.Colors.ink3)
                if showsKey { TextField("", text: $key, prompt: prompt) } else { SecureField("", text: $key, prompt: prompt) }
            }
            .textFieldStyle(.plain)
            .typography(.body)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .accessibilityLabel("API key")
            .accessibilityIdentifier("ai-key")
            Button { showsKey.toggle() } label: {
                Icon(.view, size: DS.dense(20, mac: 15)).foregroundStyle(DS.Colors.ink2)
                    .frame(width: DS.dense(36, mac: 24), height: DS.dense(36, mac: 24)).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showsKey ? "Hide key" : "Show key")
        }
        .formRowFrame()
    }

    @ViewBuilder
    private var status: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            switch check {
            case .waiting:
                if let url = URL(string: provider.apiKeyURL), !provider.apiKeyURL.isEmpty, editing == nil {
                    Link("Get a key from \(provider.rawValue)", destination: url).typography(.footnote).foregroundStyle(DS.Colors.ink).underline()
                }
            case .checking:
                HStack(spacing: DS.Spacing.sm) {
                    ProgressView().controlSize(.small)
                    Text("Checking the key…").typography(.footnote).foregroundStyle(DS.Colors.ink2)
                }
            case .works(let models):
                SettingsStatusLine(text: models.count == 1 ? "The key works. It offers 1 model." : "The key works. It offers \(models.count) models.")
            case .failed(let message):
                SettingsStatusLine(text: message, failed: true)
            }
            if let saveError { SettingsStatusLine(text: saveError, failed: true) }
        }
        .padding(.horizontal, 4)
    }

    private func checkKey() async {
        check = .waiting
        guard needsCheck else { return }
        // A changed address is checked with the key already saved.
        let candidate = trimmedKey.isEmpty ? editing.flatMap(viewModel.savedAIKey) ?? "" : trimmedKey
        guard !candidate.isEmpty else { return }
        if provider == .custom { guard AICustomEndpoint.normalizedBase(trimmedAddress) != nil else { return } }
        // Typing goes on for a moment; the task starts over with each change.
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        check = .checking
        do {
            let models = try await viewModel.models(for: provider, key: candidate, address: provider == .custom ? trimmedAddress : "")
            guard !Task.isCancelled else { return }
            model = provider.defaultModels.first(where: models.contains) ?? models[0]
            check = .works(models)
        } catch AIServiceError.unauthorized {
            guard !Task.isCancelled else { return }
            check = .failed("\(provider == .custom ? "The service" : provider.rawValue) refused this key. Check that you copied all of it.")
        } catch {
            guard !Task.isCancelled else { return }
            check = .failed(error.localizedDescription)
        }
    }

    private func save() {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = typed.isEmpty ? usualName : typed
        do {
            if var connection = editing {
                connection.name = title
                if connection.address != trimmedAddress { connection.webSearch = nil }
                connection.address = trimmedAddress
                if !models.isEmpty {
                    connection.models = models
                    connection.modelsCheckedAt = Date()
                }
                if !trimmedKey.isEmpty { connection.keyEnding = String(trimmedKey.suffix(4)) }
                try viewModel.updateAIConnection(connection, newKey: trimmedKey.isEmpty ? nil : trimmedKey)
            } else {
                let connection = AIConnection(
                    provider: provider, name: title, address: provider == .custom ? trimmedAddress : "",
                    key: trimmedKey, models: models, modelsCheckedAt: Date()
                )
                try viewModel.addAIConnection(connection, key: trimmedKey, model: isFirstKey ? model : nil)
            }
            dismiss()
        } catch {
            saveError = "Could not save the key: \(error.localizedDescription)"
        }
    }
}

/// Every model the saved keys offer, for one job. iPhone only; the Mac uses a menu.
struct AIModelPicker: View {
    let setup: AISetup
    let slot: AISlot
    let onChoose: (AIModelChoice?) -> Void
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    private var connections: [AIConnection] { setup.connections }
    private var hasManyModels: Bool { connections.reduce(0) { $0 + $1.offeredModels.count } > 8 }

    private func models(of connection: AIConnection) -> [String] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? connection.offeredModels : connection.offeredModels.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        FormPage {
            if hasManyModels { InsetField(icon: .search, prompt: "Find a model", text: $search) }
            if slot == .backup, search.isEmpty {
                FormCard { option("None", choice: nil) }
            }
            ForEach(connections) { connection in
                let models = models(of: connection)
                if !models.isEmpty {
                    FormCard(connection.name) {
                        ForEach(Array(models.enumerated()), id: \.element) { index, model in
                            if index > 0 { Hairline() }
                            option(model, choice: AIModelChoice(connectionID: connection.id, model: model))
                        }
                    }
                }
            }
        }
        .sheetFrame(slot.title, dismissTitle: "Cancel")
    }

    private func option(_ title: String, choice: AIModelChoice?) -> some View {
        let isOn = slot.choice(in: setup) == choice
        return Button {
            onChoose(choice)
            dismiss()
        } label: {
            HStack(spacing: DS.Spacing.ms) {
                CheckCircle(isOn: isOn)
                Text(title).typography(.body).fontWeight(isOn ? .semibold : .regular).foregroundStyle(DS.Colors.ink)
            }
            .formRowFrame()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
