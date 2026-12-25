import CryptoKit
import Foundation
import SwiftData

public extension JobApplication {
    /// What browser captures and shared jobs are called when the posting didn't say.
    static let unknownCompany = "Unknown Company"
    static let unknownRole = "Unknown Role"
    /// Jobs saved before the share panel existed are never marked.
    private static let detailsTrackedSince = Date(timeIntervalSince1970: 1_797_897_600) // 22 December 2026, UTC

    /// A recently saved job whose company or role could not be read.
    var needsDetails: Bool {
        status == .saved && createdAt >= Self.detailsTrackedSince
            && (companyName == Self.unknownCompany || role == Self.unknownRole)
    }
}

/// Turns captures into Saved applications. Only the app calls it, since only the app writes to the store.
@MainActor
public enum SharedJobIngestor {
    public struct Result {
        /// Saved captures that nobody has read yet.
        public var unread: [SharedJobCapture] = []
        /// True when a panel is still reading one, so another pass is worth making soon.
        public var isWaitingForPanel = false
        /// True when unsaved edits in the store couldn't be saved, so no capture was looked at.
        public var couldNotStart = false
        /// Captures that couldn't be saved this time.
        public var failed: [SharedJobCapture] = []
    }

    /// Safe to stop anywhere and run again: the application carries the capture's id, so it is only ever made once.
    /// A capture that fails is left in the queue for the next pass and doesn't hold up the others.
    public static func ingest(from queue: SharedJobQueue, into context: ModelContext, now: Date = Date()) -> Result {
        var result = Result()
        // A failed capture is rolled back, which must not take the user's own unsaved edits with it. When those can't be
        // saved, neither can a capture, so everything stays as it is until the next pass.
        if context.hasChanges {
            do {
                try context.save()
            } catch {
                print("Shared jobs wait, because earlier changes can't be saved: \(error)")
                result.couldNotStart = true
                return result
            }
        }
        recoverStuckJobs(in: queue, context: context, now: now)
        retryRefusedPages(in: queue, context: context, now: now)
        for capture in queue.captures() {
            do {
                try ingest(capture, from: queue, into: context, now: now, result: &result)
            } catch {
                context.rollback()
                result.failed.append(capture)
                print("Shared job \(capture.id) not saved yet: \(error)")
            }
        }
        if let change = queue.cycleChange, now.timeIntervalSince(change.changedAt) > SharedJobQueue.keptAfterSaving {
            try? queue.setCycleChange(nil)
        }
        return result
    }

    /// Earlier versions gave up on a job after three outages.
    private static func recoverStuckJobs(in queue: SharedJobQueue, context: ModelContext, now: Date) {
        let failed = (try? context.fetch(FetchDescriptor<JobMatchAssessment>())) ?? []
        for assessment in failed where assessment.status == .failed && AIRetryState.isOutage(assessment.lastErrorMessage) {
            guard let application = assessment.application, application.needsDetails, !queue.isUndone(application.id) else { continue }
            let text = queue.reading(for: application.id)?.pageText ?? application.jobDescription
            _ = requeue(application, pageText: text, in: queue, context: context, now: now)
        }
    }

    /// Earlier versions couldn't read sites that refuse a plain download. Jobs saved from one get a single new try.
    private static func retryRefusedPages(in queue: SharedJobQueue, context: ModelContext, now: Date) {
        guard !queue.hasRetriedRefusedPages, let applications = try? context.fetch(FetchDescriptor<JobApplication>()) else { return }
        let refused = applications.filter { application in
            application.needsDetails && (application.jobDescription ?? "").isEmpty && !queue.isUndone(application.id)
                && application.jobURL.flatMap(URL.init(string:)).map(WebPageReader.shouldLoadDirectly) == true
        }
        let results = refused.map { requeue($0, pageText: nil, in: queue, context: context, now: now) }
        if !results.contains(false) { queue.markRefusedPagesRetried() }
    }

    /// Puts a job back in the queue as if it had only been saved, with any page text kept so the page isn't fetched again.
    private static func requeue(
        _ application: JobApplication, pageText: String?, in queue: SharedJobQueue, context: ModelContext, now: Date
    ) -> Bool {
        let id = application.id
        do {
            let old = queue.receipt(for: id)
            let wasUntouched = old?.fingerprint == fingerprint(of: application)
            if !queue.holds(id) {
                try queue.save(SharedJobCapture(id: id, url: application.jobURL, createdAt: application.createdAt))
            }
            try queue.saveReading(
                SharedJobReading(outcome: .failed, calls: queue.reading(for: id)?.calls ?? [], pageText: pageText), for: id
            )
            if application.jobDescription == pageText { application.jobDescription = nil }
            if let assessment = application.matchAssessment {
                application.matchAssessment = nil
                context.delete(assessment)
            }
            try queue.markSaved(SharedJobReceipt(
                applicationID: id, isOwnApplication: true, fingerprint: wasUntouched ? fingerprint(of: application) : "",
                savedAt: old?.savedAt ?? now, appliedStep: 0
            ), for: id)
            try context.save()
            return true
        } catch {
            context.rollback()
            print("Shared job \(id) not recovered yet: \(error)")
            return false
        }
    }

    private static func ingest(
        _ capture: SharedJobCapture, from queue: SharedJobQueue, into context: ModelContext, now: Date, result: inout Result
    ) throws {
        if queue.isUndone(capture.id) {
            try undo(capture, in: queue, context: context)
            return
        }
        let reading = queue.reading(for: capture.id)
        let isSettled = reading.map { $0.outcome == .unreadable || $0.step == 2 } ?? false
        if !isSettled, queue.isBeingRead(capture.id, now: now) {
            result.isWaitingForPanel = true
            return
        }
        if try complete(with: reading, from: capture, in: queue, context: context, now: now) { return }
        let receipt = try queue.receipt(for: capture.id) ?? save(capture, reading: reading, in: queue, context: context, now: now)
        try apply(reading, to: capture, receipt: receipt, in: queue, context: context)

        // Undo can be tapped while this pass runs.
        if queue.isUndone(capture.id) {
            try undo(capture, in: queue, context: context)
            return
        }
        // A job the user deleted or filled in meanwhile isn't worth paying to read.
        let application = try application(capture.id, in: context)
        let isIncomplete = application.map { $0.needsDetails || ($0.jobDescription ?? "").isEmpty } ?? false
        if receipt.isOwnApplication, (reading?.step ?? 0) == 0, isIncomplete {
            result.unread.append(capture)
        } else if now.timeIntervalSince(receipt.savedAt) > SharedJobQueue.keptAfterSaving {
            queue.remove(capture.id)
        }
    }

    static func makeApplication(from capture: SharedJobCapture, details: SharedJobDetails?) -> JobApplication {
        func text(_ value: String?) -> String? {
            value.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        return JobApplication(
            id: capture.id,
            companyName: text(details?.company) ?? JobApplication.unknownCompany,
            role: text(details?.role) ?? JobApplication.unknownRole,
            location: text(details?.location) ?? "",
            jobURL: capture.url,
            jobDescription: text(details?.description),
            status: .saved,
            platform: Platform.resolve(rawPlatform: nil, url: capture.url ?? ""),
            currency: details?.currency ?? .usd,
            salaryMin: details?.salaryMin,
            salaryMax: details?.salaryMax,
            createdAt: capture.createdAt
        )
    }

    // MARK: - Steps

    private static func save(
        _ capture: SharedJobCapture, reading: SharedJobReading?, in queue: SharedJobQueue, context: ModelContext, now: Date
    ) throws -> SharedJobReceipt {
        func receipt(_ application: JobApplication, isOwn: Bool, step: Int) throws -> SharedJobReceipt {
            let receipt = SharedJobReceipt(
                applicationID: application.id, isOwnApplication: isOwn, fingerprint: fingerprint(of: application),
                savedAt: now, appliedStep: step
            )
            try queue.markSaved(receipt, for: capture.id)
            return receipt
        }

        // Stopped after the last save but before its receipt.
        if let saved = try application(capture.id, in: context) {
            return try receipt(saved, isOwn: true, step: 0)
        }
        if let link = DiscoveryURLCanonicalizer.canonical(capture.url),
           let tracked = try context.fetch(FetchDescriptor<JobApplication>())
               .first(where: { DiscoveryURLCanonicalizer.canonical($0.jobURL) == link }) {
            return try receipt(tracked, isOwn: false, step: 2)
        }

        let cycle = try activeCycle(noting: queue, in: context, now: now)
        let application = makeApplication(from: capture, details: reading?.details)
        context.insert(application)
        application.assignCycle(cycle)
        if application.companyName != JobApplication.unknownCompany {
            _ = try? CompanyLinkingService.ensureCompanyLinked(for: application, in: context)
        }
        try? ApplicationChecklistService().sync(for: application, trigger: .applicationCreated, in: context)
        ApplicationTimelineRecorderService.seedInitialHistory(for: application, in: context)
        try context.save()
        return try receipt(application, isOwn: true, step: 0)
    }

    /// Gives a job saved without a description the one these screenshots hold, instead of adding a second job.
    private static func complete(
        with reading: SharedJobReading?, from capture: SharedJobCapture, in queue: SharedJobQueue, context: ModelContext, now: Date
    ) throws -> Bool {
        guard capture.screenshotCount != nil, let reading, let details = reading.details else { return false }
        let old = queue.receipt(for: capture.id)
        guard old == nil || (old!.isOwnApplication && old!.appliedStep == 0) else { return false }
        // The app may have saved these screenshots as a job of their own before they were read.
        let own = try application(capture.id, in: context)
        if let old {
            guard let own, old.fingerprint == fingerprint(of: own) else { return false }
        }
        let jobs = try context.fetch(FetchDescriptor<JobApplication>())
        guard let match = TrackedJob.toComplete(with: details, from: capture, among: jobs.map(TrackedJob.init)),
              let job = jobs.first(where: { $0.id == match.id }) else { return false }

        let before = SharedJobDetails(
            location: job.location, salaryMin: job.salaryMin, salaryMax: job.salaryMax, currency: job.currency
        )
        put(reading, from: capture, into: job, in: context)
        if let own { context.delete(own) }
        try context.save()
        try queue.markSaved(SharedJobReceipt(
            applicationID: job.id, isOwnApplication: false, fingerprint: fingerprint(of: job), savedAt: now,
            appliedStep: 2, beforeCompleting: before
        ), for: capture.id)
        return true
    }

    /// The cycle a job added by hand would join. Without it, the launch backfill would put the job in a second active cycle.
    private static func activeCycle(noting queue: SharedJobQueue, in context: ModelContext, now: Date) throws -> JobSearchCycle {
        if let active = try JobSearchCycleMigrationService.activeCycle(in: context) { return active }
        let endDates = Dictionary(
            try context.fetch(FetchDescriptor<JobSearchCycle>()).map { ($0.id, $0.endDate) }, uniquingKeysWith: { first, _ in first }
        )
        let cycle = try JobSearchCycleMigrationService.ensureActiveCycle(in: context, referenceDate: now)
        try queue.setCycleChange(SharedJobCycleChange(
            cycleID: cycle.id, wasReopened: endDates[cycle.id] != nil, previousEndDate: endDates[cycle.id] ?? nil, changedAt: now
        ))
        return cycle
    }

    /// Removes the cycle a shared job brought in, or ends the one it reopened, unless anything else has joined it since.
    private static func restoreCycle(_ cycle: JobSearchCycle, in queue: SharedJobQueue, context: ModelContext) throws {
        guard let change = queue.cycleChange, change.cycleID == cycle.id, cycle.isActive else { return }
        let applications = (cycle.applications ?? []).filter { !$0.isDeleted }
        let joined = applications.contains { $0.createdAt >= change.changedAt || queue.receipt(for: $0.id) != nil }
        let hasNewGoals = (cycle.goals ?? []).contains { $0.createdAt >= change.changedAt }
        guard !joined, !hasNewGoals else { return }
        if change.wasReopened {
            cycle.end(on: change.previousEndDate ?? change.changedAt)
            cycle.endDate = change.previousEndDate
        } else if applications.isEmpty {
            context.delete(cycle)
        } else {
            return
        }
        try context.save()
        try queue.setCycleChange(nil)
    }

    /// Fills what is still empty, so anything the user typed meanwhile stays.
    private static func apply(
        _ reading: SharedJobReading?, to capture: SharedJobCapture, receipt: SharedJobReceipt,
        in queue: SharedJobQueue, context: ModelContext
    ) throws {
        guard receipt.isOwnApplication, let reading, reading.step > receipt.appliedStep,
              let application = try application(capture.id, in: context) else { return }
        let wasUntouched = fingerprint(of: application) == receipt.fingerprint
        put(reading, from: capture, into: application, in: context)
        try context.save()

        var updated = receipt
        updated.appliedStep = reading.step
        if wasUntouched { updated.fingerprint = fingerprint(of: application) }
        try queue.markSaved(updated, for: capture.id)
    }

    private static func put(
        _ reading: SharedJobReading, from capture: SharedJobCapture, into application: JobApplication, in context: ModelContext
    ) {
        // After a refusal the page's own text is kept as the description, so the job can be read again later.
        if let details = reading.details ?? reading.pageText.map({ SharedJobDetails(description: $0) }) {
            fillEmptyFields(of: application, from: makeApplication(from: capture, details: details))
        }
        // The Mac may have noted meanwhile that the job had no description yet; that is no score.
        let isUnscored = application.matchAssessment.map { $0.status == .blocked } ?? true
        if let score = reading.score, isUnscored,
           score.jobDescriptionHash == JobMatchScoringService.jobDescriptionHash(for: application) {
            let assessment = assessment(for: application, in: context)
            assessment.applyReadyState(
                overallScore: score.overallScore, skillsScore: score.skillsScore, experienceScore: score.experienceScore,
                salaryScore: score.salaryScore, locationScore: score.locationScore,
                matchedSkills: score.matchedSkills, missingSkills: score.missingSkills,
                summary: score.summary, gapAnalysis: score.gapAnalysis, resumeRevisionID: reading.resumeRevisionID,
                jobDescriptionHash: score.jobDescriptionHash, preferencesFingerprint: score.preferencesFingerprint,
                scoringVersion: score.scoringVersion, scoredAt: score.scoredAt
            )
        }
        if let problem = reading.problem, isUnscored {
            // Recorded as failed, so the automatic scoring doesn't send the same request again.
            assessment(for: application, in: context).applyFailedState(
                resumeRevisionID: reading.resumeRevisionID,
                jobDescriptionHash: JobMatchScoringService.jobDescriptionHash(for: application),
                preferencesFingerprint: nil, scoringVersion: JobMatchScoringService.scoringVersion, errorMessage: problem
            )
        }
    }

    private static func assessment(for application: JobApplication, in context: ModelContext) -> JobMatchAssessment {
        if let existing = application.matchAssessment { return existing }
        let assessment = JobMatchAssessment()
        context.insert(assessment)
        application.assignMatchAssessment(assessment)
        return assessment
    }

    /// Puts what was read from text the user pasted into the job; the pasted posting replaces the old description.
    public static func fill(_ application: JobApplication, with details: SharedJobDetails) {
        let read = makeApplication(from: SharedJobCapture(id: application.id), details: details)
        if read.jobDescription != nil { application.jobDescription = nil }
        fillEmptyFields(of: application, from: read)
    }

    private static func fillEmptyFields(of application: JobApplication, from read: JobApplication) {
        if application.companyName == JobApplication.unknownCompany, read.companyName != JobApplication.unknownCompany {
            application.companyName = read.companyName
            if let context = application.modelContext {
                _ = try? CompanyLinkingService.ensureCompanyLinked(for: application, in: context)
            }
        }
        if application.role == JobApplication.unknownRole { application.role = read.role }
        if application.location.isEmpty { application.location = read.location }
        if (application.jobDescription ?? "").isEmpty { application.jobDescription = read.jobDescription }
        if application.salaryMin == nil, application.salaryMax == nil, read.salaryMin != nil || read.salaryMax != nil {
            application.currency = read.currency
            application.setSalaryRange(min: read.salaryMin, max: read.salaryMax)
        }
        application.updateTimestamp()
    }

    /// Deletes only the application this capture made, and only while it is as the capture left it.
    private static func undo(_ capture: SharedJobCapture, in queue: SharedJobQueue, context: ModelContext) throws {
        if let receipt = queue.receipt(for: capture.id), let before = receipt.beforeCompleting {
            if let job = try application(receipt.applicationID, in: context), receipt.fingerprint == fingerprint(of: job) {
                job.jobDescription = nil
                job.location = before.location
                job.currency = before.currency
                job.setSalaryRange(min: before.salaryMin, max: before.salaryMax)
                if let assessment = job.matchAssessment {
                    job.matchAssessment = nil
                    context.delete(assessment)
                }
                try context.save()
            }
            queue.remove(capture.id)
            return
        }
        if let application = try application(capture.id, in: context) {
            let receipt = queue.receipt(for: capture.id)
            // Without a receipt the app stopped right after saving, before the user could have changed anything.
            if receipt == nil || receipt?.fingerprint == fingerprint(of: application) {
                let cycle = application.cycle
                context.delete(application)
                try context.save()
                queue.remove(capture.id)
                if let cycle { try restoreCycle(cycle, in: queue, context: context) }
            }
        }
        queue.remove(capture.id)
    }

    private static func application(_ id: UUID, in context: ModelContext) throws -> JobApplication? {
        var descriptor = FetchDescriptor<JobApplication>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// Everything a person can change on an application. The app's own upkeep, such as scores and time stamps, is left out.
    static func fingerprint(of application: JobApplication) -> String {
        let fields: [String] = [
            application.companyName, application.role, application.location, application.jobURL ?? "",
            application.jobDescription ?? "", application.overviewMarkdown ?? "",
            application.status.rawValue, application.priority.rawValue, application.source.rawValue, application.platform.rawValue,
            application.currency.rawValue, application.interviewStage?.rawValue ?? "", application.seniorityOverride?.rawValue ?? "",
            application.cycle?.id.uuidString ?? "",
            "\(application.salaryMin ?? -1)", "\(application.salaryMax ?? -1)",
            "\(application.expectedSalaryMin ?? -1)", "\(application.expectedSalaryMax ?? -1)",
            "\(application.hasExpectedCompensation)", "\(application.hasOfferDetails)",
            "\(application.postedBonusCompensation ?? -1)", "\(application.postedEquityCompensation ?? -1)",
            stamp(application.appliedDate), stamp(application.nextFollowUpDate), stamp(application.postedAt),
            stamp(application.applicationDeadline), "\(application.isInApplyQueue)",
            "\((application.activities ?? []).filter { !$0.isSystemGenerated }.count)",
            "\((application.tasks ?? []).filter { !$0.isSmartChecklistItem || $0.isCompleted }.count)",
            "\(application.dismissedChecklistTemplateIDs.count)", "\(application.contactLinks?.count ?? 0)",
            "\(application.attachments?.count ?? 0)", "\(application.resumeSnapshots?.count ?? 0)",
            "\(application.referralAttempts?.count ?? 0)", "\(application.prepPlans?.count ?? 0)",
            "\(application.coverLetterDraft != nil)", "\(application.pendingTailoringProposalJSON != nil)"
        ]
        let data = (try? JSONEncoder().encode(fields)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func stamp(_ date: Date?) -> String {
        date.map { String($0.timeIntervalSinceReferenceDate) } ?? ""
    }
}
