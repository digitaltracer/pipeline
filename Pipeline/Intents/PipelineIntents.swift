import AppIntents
import Foundation
import SwiftData
import PipelineKit

/// The store the intents read, handed over by the app at launch.
@MainActor
enum PipelineIntentStore {
    private(set) static var container: ModelContainer?

    static func configure(container: ModelContainer) {
        self.container = container
        PipelineAppShortcuts.updateAppShortcutParameters()
        #if DEBUG
        PipelineIntentsTourHook.runIfAsked()
        #endif
    }

    /// With app lock on, Siri and Shortcuts get no company, role or status, since they can run on a locked phone.
    static var hidesDetails: Bool {
        UserDefaults.standard.bool(forKey: Constants.UserDefaultsKeys.appLockEnabled)
    }

    static func applications() throws -> [JobApplication] {
        guard let container else { throw PipelineIntentError.notReady }
        return try container.mainContext.fetch(FetchDescriptor<JobApplication>())
    }
}

enum PipelineIntentError: Error, CustomLocalizedStringResourceConvertible {
    case emptyText
    case tooLarge
    case notReady
    case locked
    case notFound

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .emptyText: return "There's no text to import."
        case .tooLarge: return "The text is larger than 2 MB, too large for an import."
        case .notReady: return "Pipeline isn't ready yet. Try again in a moment."
        case .locked: return "App lock is on, so Pipeline doesn't list applications here. Open Pipeline to find one."
        case .notFound: return "That application isn't in Pipeline anymore."
        }
    }
}

// MARK: - Import

/// Opens text from an assistant on the review screen. Nothing is saved until the user applies it there.
struct ImportIntoPipelineIntent: AppIntent {
    static let title: LocalizedStringResource = "Import into Pipeline"
    static let description: IntentDescription? = IntentDescription(
        "Opens a Pipeline import from Claude, ChatGPT or Gemini on the review screen. Nothing changes until you apply it.",
        categoryName: "Imports"
    )
    static let openAppWhenRun = true

    @Parameter(
        title: "Import",
        description: "The assistant's reply, or the import itself.",
        inputOptions: String.IntentInputOptions(multiline: true),
        inputConnectionBehavior: .connectToPreviousIntentResult
    )
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Import \(\.$text) into Pipeline")
    }

    init() {}

    init(text: String) {
        self.text = text
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PipelineIntentError.emptyText }
        guard trimmed.utf8.count <= PipelineImportCoordinator.maxFileBytes else { throw PipelineIntentError.tooLarge }
        ImportReviewPresenter.shared.open(.text(trimmed, origin: .paste))
        return .result()
    }
}

/// Opens the review screen's list of imports waiting to be reviewed.
struct ShowWaitingImportsIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Imports Waiting for Review"
    static let description: IntentDescription? = IntentDescription(
        "Opens the imports that wait for you to review them in Pipeline.",
        categoryName: "Imports"
    )
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        ImportReviewPresenter.shared.openWaitingImports(showEmpty: true)
        return .result()
    }
}

// MARK: - Applications

struct OpenApplicationIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Application"
    static let description: IntentDescription? = IntentDescription("Opens an application in Pipeline.", categoryName: "Applications")
    static let openAppWhenRun = true

    @Parameter(title: "Application")
    var target: ApplicationEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard try PipelineIntentStore.applications().contains(where: { $0.id == target.id }) else {
            throw PipelineIntentError.notFound
        }
        NotificationService.shared.handleDeepLinkURL(PipelineDeepLinkService.applicationURL(applicationID: target.id))
        return .result()
    }
}

#if DEBUG
/// Lets the UI tour run an intent's own perform step, since the tour can't drive Shortcuts.
@MainActor
enum PipelineIntentsTourHook {
    static let argument = "-uiTestRunIntent"

    static let sampleReply = """
    Here's the Pipeline import for the Fabrikam email:

    ```json
    {"pipelineImport": 1, "source": {"kind": "email", "ref": "tour-shortcut"}, "items": [
      {"type": "status", "match": {"company": "Fabrikam", "role": "Backend Engineer"}, "status": "interviewing",
       "evidence": "We'd like to set up a call with the team next week."},
      {"type": "task", "match": {"company": "Fabrikam"}, "title": "Send times for a call"}]}
    ```

    Copy it and choose Paste Import in Pipeline.
    """

    static func runIfAsked() {
        let arguments = ProcessInfo.processInfo.arguments
        guard UITestSupport.usesIsolatedStore,
              let index = arguments.firstIndex(of: argument),
              arguments.indices.contains(index + 1) else { return }
        let name = arguments[index + 1]
        Task { @MainActor in
            // Later than launch, as when Shortcuts hands text to a running app.
            try? await Task.sleep(for: .seconds(3))
            switch name {
            case "import":
                _ = try? await ImportIntoPipelineIntent(text: sampleReply).perform()
            case "waiting":
                _ = try? await ShowWaitingImportsIntent().perform()
            case "open":
                guard let match = try? await ApplicationEntityQuery().entities(matching: "Contoso").first else { return }
                let intent = OpenApplicationIntent()
                intent.target = match
                _ = try? await intent.perform()
            default:
                break
            }
        }
    }
}
#endif
