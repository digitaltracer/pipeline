import Foundation
import SwiftData

/// Saves a job captured by the Chrome or Safari extension. Runs in the extension's own process, on the app's store.
public enum BrowserCaptureSaveService {
    @MainActor
    public static func save(
        company: String,
        title: String,
        url: String,
        location: String,
        description: String,
        contact: BrowserCapturedContact?,
        platform: String,
        saveForLater: Bool,
        postedAt: Date?,
        applicationDeadline: Date?,
        in context: ModelContext,
        onContactFailure: (Error) -> Void = { _ in }
    ) throws -> JobApplication {
        let cycle = try JobSearchCycleMigrationService.ensureActiveCycle(in: context)
        let application = JobApplication(
            companyName: company.isEmpty ? JobApplication.unknownCompany : company,
            role: title.isEmpty ? JobApplication.unknownRole : title,
            location: location,
            jobURL: url.isEmpty ? nil : url,
            jobDescription: description.isEmpty ? nil : description,
            status: .saved,
            platform: Platform.resolve(rawPlatform: platform, url: url),
            isInApplyQueue: saveForLater,
            queuedAt: saveForLater ? Date() : nil,
            postedAt: postedAt,
            applicationDeadline: applicationDeadline
        )

        context.insert(application)
        application.assignCycle(cycle)
        _ = try? CompanyLinkingService.ensureCompanyLinked(for: application, in: context)
        do {
            try BrowserCaptureContactService.attach(contact, to: application, in: context)
        } catch {
            onContactFailure(error)
        }
        try? ApplicationChecklistService().sync(for: application, trigger: .applicationCreated, in: context)
        ApplicationTimelineRecorderService.seedInitialHistory(for: application, in: context)

        // Saved even if checklist sync skipped the save.
        if context.hasChanges {
            try context.save()
        }
        return application
    }
}
