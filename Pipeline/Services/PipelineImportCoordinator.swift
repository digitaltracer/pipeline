import Foundation
import Observation
import SwiftData
import PipelineKit

extension Notification.Name {
    static let pipelineImportsDidChange = Notification.Name("pipelineImportsDidChange")
}

/// What the review screen opens.
struct ImportReviewRequest: Identifiable, Equatable {
    enum Content: Equatable {
        case waitingList
        case pending(PendingPipelineImport)
        case text(String, origin: PipelineImportOrigin)
        /// A file or link that couldn't be read; the message says why.
        case unreadable(String)
    }

    let id = UUID()
    let content: Content
}

/// Holds the next review request until ContentView can show it: after other sheets close and the app is unlocked.
@MainActor
@Observable
final class ImportReviewPresenter {
    static let shared = ImportReviewPresenter()

    var queued: ImportReviewRequest?

    func open(_ content: ImportReviewRequest.Content) {
        queued = ImportReviewRequest(content: content)
    }

    /// One waiting import opens straight away; several open the list. With none, only a link shows the empty list.
    func openWaitingImports(showEmpty: Bool = false) {
        let waiting = PipelineImportCoordinator.waitingImports()
        if waiting.count == 1, let only = waiting.first {
            open(.pending(only))
        } else if !waiting.isEmpty || showEmpty {
            open(.waitingList)
        }
    }
}

/// The app's side of an import: the user's settings going in, and the follow-up work a change made by hand gets.
@MainActor
enum PipelineImportCoordinator {
    nonisolated static let fileExtension = "pipelineimport"
    static let maxFileBytes = 2 * 1024 * 1024
    private static let presentedIDsKey = "PipelineImportCoordinator.presentedIDs"

    static var decodingOptions: PipelineImportDecodingOptions {
        PipelineImportDecodingOptions(customStatuses: CustomValuesStore.customStatuses())
    }

    /// The shared waiting list, or a throwaway one under the UI tour.
    static let waitingListDefaults: UserDefaults? = {
        guard UITestSupport.usesIsolatedStore else { return PendingPipelineImportService.sharedDefaults }
        let name = "io.github.digitaltracer.pipeline.uitest-imports"
        let defaults = UserDefaults(suiteName: name)
        defaults?.removePersistentDomain(forName: name)
        UITestSupport.seedPendingImports(in: defaults)
        return defaults
    }()

    static func waitingImports() -> [PendingPipelineImport] {
        PendingPipelineImportService.loadAll(in: waitingListDefaults)
    }

    static func removeFromWaitingList(_ id: UUID) {
        PendingPipelineImportService.remove(id: id, in: waitingListDefaults)
    }

    /// Imports not yet shown on this device; marks them shown, like the browser-capture list does.
    static func claimUnpresented() -> [PendingPipelineImport] {
        guard let defaults = waitingListDefaults else { return [] }
        let waiting = waitingImports()
        let presented = Set(defaults.stringArray(forKey: presentedIDsKey) ?? [])
        let fresh = waiting.filter { !presented.contains($0.id.uuidString) }
        defaults.set(waiting.map(\.id.uuidString), forKey: presentedIDsKey)
        return fresh
    }

    // MARK: - Opening

    /// Files, import links and the waiting-list link; checked before the app's other link handling.
    nonisolated static func handlesURL(_ url: URL) -> Bool {
        if url.isFileURL { return url.pathExtension.lowercased() == fileExtension }
        return PipelineImportLink.isImportLink(url) || PipelineImportLink.isReviewLink(url)
    }

    static func open(_ url: URL) {
        let presenter = ImportReviewPresenter.shared
        if url.isFileURL {
            do {
                presenter.open(.text(try readImportFile(url), origin: .file))
            } catch {
                presenter.open(.unreadable(error.localizedDescription))
            }
        } else if PipelineImportLink.isReviewLink(url) {
            presenter.openWaitingImports(showEmpty: true)
        } else {
            do {
                presenter.open(.text(try PipelineImportLink.json(from: url), origin: .link))
            } catch {
                presenter.open(.unreadable(error.localizedDescription))
            }
        }
    }

    private static func readImportFile(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            if isInboxCopy(url) { try? FileManager.default.removeItem(at: url) }
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= maxFileBytes else { throw ImportFileError.tooLarge }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ImportFileError.unreadable
        }
        guard data.count <= maxFileBytes else { throw ImportFileError.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw ImportFileError.notText }
        return text
    }

    /// iOS copies a file shared from another app into this app's inbox; the review screen keeps the text, so the copy goes.
    private static func isInboxCopy(_ url: URL) -> Bool {
        #if os(iOS)
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let roots = [
            FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("Inbox"),
            FileManager.default.temporaryDirectory
        ].compactMap { $0?.standardizedFileURL.resolvingSymlinksInPath().path }
        return path.contains("Inbox") && roots.contains { path.hasPrefix($0 + "/") }
        #else
        return false
        #endif
    }

    private enum ImportFileError: LocalizedError {
        case tooLarge, unreadable, notText

        var errorDescription: String? {
            switch self {
            case .tooLarge: return "The file is larger than 2 MB, too large for an import."
            case .unreadable: return "Pipeline couldn't open the file. Try saving it again."
            case .notText: return "The file isn't text, so it isn't a Pipeline import."
            }
        }
    }

    // MARK: - Applying

    /// Applies the ticked items, runs the follow-up work, and keeps only failed items on the waiting list.
    static func apply(
        _ plan: PipelineImportPlan,
        indices: Set<Int>,
        origin: PipelineImportOrigin,
        pendingID: UUID?,
        in context: ModelContext
    ) async -> PipelineImportResult {
        let result = PipelineImportService.apply(plan, indices: indices, origin: origin, in: context)
        if let pendingID {
            let failed = result.failed.map(\.index)
            if failed.isEmpty {
                removeFromWaitingList(pendingID)
            } else {
                try? PendingPipelineImportService.setPendingIndices(failed, for: pendingID, in: waitingListDefaults)
            }
        }
        await finishApplying(result, in: context)
        return result
    }

    /// Reminders, Google Calendar and task reminders for what the import changed.
    static func finishApplying(_ result: PipelineImportResult, in context: ModelContext) async {
        let applications = (try? context.fetch(FetchDescriptor<JobApplication>())) ?? []
        for id in result.touchedApplicationIDs {
            guard let application = applications.first(where: { $0.id == id }) else { continue }
            await NotificationService.shared.syncReminderState(for: application)
        }

        for activityID in result.createdInterviewActivityIDs {
            guard let application = applications.first(where: { app in
                app.activities?.contains(where: { $0.id == activityID }) == true
            }), let activity = application.activities?.first(where: { $0.id == activityID }) else { continue }
            await GoogleCalendarInterviewSyncCoordinator.shared.syncActivity(activity, for: application, in: context)
        }

        for taskID in result.createdTaskIDs {
            guard let task = applications.lazy.compactMap({ $0.tasks?.first(where: { $0.id == taskID }) }).first else { continue }
            await NotificationService.shared.syncTaskReminder(for: task)
        }
    }

    /// Puts an import on the review screen's waiting list and tells the app to show it.
    @discardableResult
    static func enqueueForReview(
        json: String,
        origin: PipelineImportOrigin,
        pendingIndices: [Int]? = nil
    ) throws -> PendingPipelineImport {
        let pending = try PendingPipelineImportService.enqueue(
            PendingPipelineImport(json: json, origin: origin, pendingIndices: pendingIndices),
            in: waitingListDefaults
        )
        NotificationCenter.default.post(name: .pipelineImportsDidChange, object: nil)
        return pending
    }
}
