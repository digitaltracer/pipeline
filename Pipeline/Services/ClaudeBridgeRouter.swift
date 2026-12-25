import Foundation
import SwiftData
import PipelineKit
import PipelineMCPCore

/// Answers one bridge request from the MCP helper, on the main context, so every change takes the
/// app's own path: it shows on screen, syncs to iCloud and gets the reminders a change made by hand gets.
@MainActor
final class ClaudeBridgeRouter {
    static let lockedMessage = "Pipeline is locked, so nothing can be read until the user unlocks it on their Mac. submit_import still works: it queues every item for the user's review without reading anything."
    private static let timelineLimit = 20

    private let container: ModelContainer
    private let isLocked: () -> Bool
    private let now: () -> Date

    init(container: ModelContainer, isLocked: @escaping () -> Bool, now: @escaping () -> Date = Date.init) {
        self.container = container
        self.isLocked = isLocked
        self.now = now
    }

    private var context: ModelContext { container.mainContext }

    func handle(_ line: Data) async -> Data {
        guard let request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let id = request["id"] as? Int,
              let methodName = request["method"] as? String else {
            return Self.reply(id: nil, failure: Failure(.invalidRequest, "Send one JSON object per line with a numeric id and a method."))
        }
        do {
            guard let method = PipelineBridgeMethod(rawValue: methodName) else {
                let known = PipelineBridgeMethod.allCases.map(\.rawValue).joined(separator: ", ")
                throw Failure(.unknownMethod, "Unknown method \(methodName). Known: \(known).")
            }
            if request["params"] != nil, !(request["params"] is [String: Any]) {
                throw Failure(.invalidParams, "params must be an object.")
            }
            let params = request["params"] as? [String: Any] ?? [:]
            return Self.reply(id: id, result: try await dispatch(method, params: params))
        } catch let failure as Failure {
            return Self.reply(id: id, failure: failure)
        } catch {
            return Self.reply(id: id, failure: Failure(.failed, error.localizedDescription))
        }
    }

    private func dispatch(_ method: PipelineBridgeMethod, params: [String: Any]) async throws -> [String: Any] {
        if isLocked() {
            switch method {
            case .status: break
            case .submitImport: return try queueWhileLocked(params)
            default: throw Failure(.locked, Self.lockedMessage)
            }
        }
        switch method {
        case .status:
            return status()
        case .overview:
            try Params(params).allow([])
            return try overview()
        case .findApplications:
            return try findApplications(Params(params))
        case .getApplication:
            return try getApplication(Params(params))
        case .findContacts:
            return try findContacts(Params(params))
        case .previewImport:
            return try previewImport(params)
        case .submitImport:
            return try await submitImport(params)
        }
    }

    // MARK: - Reads

    private func status() -> [String: Any] {
        let now = now()
        return [
            "app": "Pipeline",
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
            "today": Self.day(now),
            "now": Self.moment(now),
            "timeZone": TimeZone.current.identifier,
            "locked": isLocked(),
        ]
    }

    private func overview() throws -> [String: Any] {
        let now = now()
        let calendar = Calendar.current
        let weekAhead = calendar.date(byAdding: .day, value: 7, to: now) ?? now
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: now) ?? now
        let applications = try context.fetch(FetchDescriptor<JobApplication>())

        var counts: [String: Int] = [:]
        for application in applications {
            counts[Self.statusKey(application.status), default: 0] += 1
        }

        let interviews = applications.flatMap { application in
            (application.activities ?? [])
                .filter { $0.kind == .interview && $0.occurredAt >= now && $0.occurredAt <= weekAhead }
                .map { (application, $0) }
        }
        .sorted { $0.1.occurredAt < $1.1.occurredAt }
        .map { application, activity in
            Self.compact([
                "at": Self.moment(activity.occurredAt),
                "stage": activity.interviewStage?.displayName,
                "durationMinutes": activity.scheduledDurationMinutes,
                "application": Self.reference(application),
            ])
        }

        let followUps = applications
            .filter { Self.isOpen($0) }
            .compactMap { application -> (JobApplication, Date)? in
                guard let date = application.nextFollowUpDate, date <= weekAhead else { return nil }
                return (application, date)
            }
            .sorted { $0.1 < $1.1 }
            .map { application, date in
                ["due": Self.day(date), "overdue": date < calendar.startOfDay(for: now), "application": Self.reference(application)] as [String: Any]
            }

        let tasks = applications.filter { Self.isOpen($0) }.flatMap { application in
            (application.tasks ?? [])
                .filter { !$0.isCompleted && ($0.dueDate.map { $0 <= weekAhead } ?? false) }
                .map { (application, $0) }
        }
        .sorted { ($0.1.dueDate ?? .distantFuture) < ($1.1.dueDate ?? .distantFuture) }
        .map { application, task in
            Self.compact([
                "title": task.displayTitle,
                "due": task.dueDate.map(Self.dayOrMoment),
                "overdue": (task.dueDate ?? .distantFuture) < calendar.startOfDay(for: now),
                "application": Self.reference(application),
            ])
        }

        let changed = applications
            .filter { $0.updatedAt >= weekAgo }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(20)
            .map(summary)

        let waiting = PipelineImportCoordinator.waitingImports()
        let waitingItems = waiting.reduce(0) { total, pending in
            total + (pending.pendingIndices?.count ?? Self.itemCount(in: pending.json))
        }

        return [
            "today": Self.day(now),
            "applications": ["total": applications.count, "byStatus": counts] as [String: Any],
            "interviewsNext7Days": interviews,
            "followUpsDue": followUps,
            "tasksDueThisWeek": tasks,
            "applyQueue": applications.filter(\.isQueuedForApplyLater).count,
            "changedLast7Days": Array(changed),
            "waitingForReview": ["imports": waiting.count, "items": waitingItems],
            "weekEnds": Self.day(weekAhead),
        ]
    }

    private func findApplications(_ params: Params) throws -> [String: Any] {
        try params.allow(["query", "company", "status", "jobURL", "limit"])
        let query = try params.string("query").map(Self.folded)
        let company = try params.string("company")
        let status = try params.string("status").map(Self.folded)
        let jobURL = try params.string("jobURL").map(Self.normalizedURL)
        let limit = try params.limit(default: 20, maximum: 100)

        let matching = try context.fetch(FetchDescriptor<JobApplication>())
            .filter { application in
                if let company {
                    let wanted = CompanyProfile.normalizedName(from: company)
                    let have = CompanyProfile.normalizedName(from: application.companyName)
                    guard have == wanted || Self.folded(application.companyName).contains(Self.folded(company)) else { return false }
                }
                if let status, Self.folded(Self.statusKey(application.status)) != status { return false }
                if let jobURL, application.jobURL.map(Self.normalizedURL) != jobURL { return false }
                if let query {
                    let fields = [application.companyName, application.role, application.location, application.jobURL ?? ""]
                    guard fields.contains(where: { Self.folded($0).contains(query) }) else { return false }
                }
                return true
            }
            .sorted { $0.updatedAt > $1.updatedAt }

        return ["items": matching.prefix(limit).map(summary), "total": matching.count]
    }

    private func getApplication(_ params: Params) throws -> [String: Any] {
        try params.allow(["id"])
        guard let raw = try params.string("id") else { throw Failure(.invalidParams, "id is required.") }
        guard let id = UUID(uuidString: raw) else {
            throw Failure(.invalidParams, "\(raw) isn't an application id. Use one from find_applications.")
        }
        let applications = try context.fetch(FetchDescriptor<JobApplication>(predicate: #Predicate { $0.id == id }))
        guard let application = applications.first else {
            throw Failure(.notFound, "No application has the id \(raw). Use find_applications to get current ids.")
        }
        let startOfToday = Calendar.current.startOfDay(for: now())

        var result = summary(application)
        let salary: [String: Any]? = application.salaryMin == nil && application.salaryMax == nil ? nil : Self.compact([
            "min": application.salaryMin, "max": application.salaryMax, "currency": application.currency.rawValue,
        ])
        let offer: [String: Any]? = application.hasOfferDetails ? Self.compact([
            "base": application.offerBaseCompensation,
            "bonus": application.offerBonusCompensation,
            "equity": application.offerEquityCompensation,
            "currency": application.currency.rawValue,
            "paidTimeOff": application.offerPTOText,
            "remotePolicy": application.offerRemotePolicyText,
        ]) : nil
        let description = application.jobDescription.map { $0.count > 4_000 ? String($0.prefix(4_000)) + "…" : $0 }

        for (key, value) in Self.compact([
            "priority": application.priority.rawValue,
            "source": application.source.rawValue,
            "platform": application.platform.rawValue,
            "salary": salary,
            "offer": offer,
            "appliedDate": application.appliedDate.map(Self.day),
            "postedAt": application.postedAt.map(Self.day),
            "deadline": application.applicationDeadline.map(Self.day),
            "inApplyQueue": application.isInApplyQueue,
            "interviewStage": application.interviewStage?.displayName,
            "jobDescription": description,
            "createdAt": Self.moment(application.createdAt),
        ]) {
            result[key] = value
        }

        result["contacts"] = application.sortedContactLinks.compactMap { link -> [String: Any]? in
            guard let contact = link.contact else { return nil }
            return Self.compact([
                "id": contact.id.uuidString,
                "name": contact.fullName,
                "email": contact.email,
                "title": contact.title,
                "role": Self.roleKey(link.role),
            ])
        }
        result["upcomingInterviews"] = application.sortedInterviewActivities
            .filter { $0.occurredAt >= startOfToday }
            .reversed()
            .map { activity in
                Self.compact([
                    "at": Self.moment(activity.occurredAt),
                    "stage": activity.interviewStage?.displayName,
                    "durationMinutes": activity.scheduledDurationMinutes,
                    "with": activity.contact?.fullName,
                    "notes": activity.notes.map { Self.clipped($0, 500) },
                ])
            }
        result["openTasks"] = application.sortedTasks.filter { !$0.isCompleted }.map { task in
            Self.compact(["title": task.displayTitle, "due": task.dueDate.map(Self.dayOrMoment), "notes": task.normalizedNotes])
        }
        result["timeline"] = application.sortedActivities.prefix(Self.timelineLimit).map { activity in
            Self.compact([
                "at": Self.moment(activity.occurredAt),
                "kind": activity.kind.rawValue,
                "title": activity.title,
                "notes": activity.notes.map { Self.clipped($0, 500) },
                "contact": activity.contact?.fullName,
                "viaAssistant": activity.importOrigin == nil ? nil : true,
            ])
        }
        return result
    }

    private func findContacts(_ params: Params) throws -> [String: Any] {
        try params.allow(["query", "email", "company", "limit"])
        let query = try params.string("query").map(Self.folded)
        let email = try params.string("email").map(Self.folded)
        let company = try params.string("company")
        let limit = try params.limit(default: 20, maximum: 100)

        let matching = try context.fetch(FetchDescriptor<Contact>())
            .filter { contact in
                if let email, contact.email.map(Self.folded) != email { return false }
                if let company {
                    let companies = [contact.companyName ?? ""] + contact.linkedApplications.map(\.companyName)
                    let wanted = CompanyProfile.normalizedName(from: company)
                    guard companies.contains(where: { !$0.isEmpty && CompanyProfile.normalizedName(from: $0) == wanted }) else { return false }
                }
                if let query {
                    let fields = [contact.fullName, contact.email ?? "", contact.companyName ?? "", contact.title ?? ""]
                    guard fields.contains(where: { Self.folded($0).contains(query) }) else { return false }
                }
                return true
            }
            .sorted { $0.updatedAt > $1.updatedAt }

        let items = matching.prefix(limit).map { contact in
            Self.compact([
                "id": contact.id.uuidString,
                "name": contact.fullName,
                "email": contact.email,
                "phone": contact.phone,
                "title": contact.title,
                "company": contact.companyName,
                "linkedInURL": contact.linkedInURL,
                "applications": (contact.applicationLinks ?? []).compactMap { link -> [String: Any]? in
                    guard let application = link.application else { return nil }
                    var reference = Self.reference(application)
                    reference["status"] = Self.statusKey(application.status)
                    reference["contactRole"] = Self.roleKey(link.role)
                    return reference
                },
            ])
        }
        return ["items": Array(items), "total": matching.count]
    }

    // MARK: - Imports

    private func decode(_ params: [String: Any]) throws -> PipelineImport {
        do {
            return try PipelineImportDecoder.decode(object: params, options: PipelineImportCoordinator.decodingOptions)
        } catch let error as PipelineImportDecodingError {
            let lines = error.issues.map { "- \($0)" }.joined(separator: "\n")
            throw Failure(.invalidImport, "Nothing was saved. Fix every problem below and send the whole import again:\n\(lines)")
        }
    }

    private func previewImport(_ params: [String: Any]) throws -> [String: Any] {
        let plan = try PipelineImportService.plan(decode(params), in: context)
        let review = Self.reviewIndices(in: plan)
        let applications = try applicationsByID()
        let items = plan.items.map { planned -> [String: Any] in
            var item = describe(planned, applications: applications)
            item["outcome"] = outcome(planned, waitsForReview: review.contains(planned.index))
            return item
        }
        let ready = plan.items.filter { $0.isApplicable && !review.contains($0.index) }.count
        return [
            "nothingSaved": true,
            "items": items,
            "summary": "Sending this would save \(ready), leave \(review.count) waiting for review in Pipeline, and skip \(plan.items.count - ready - review.count).",
        ]
    }

    /// While locked nothing is read or applied: the whole import waits for review, so the user decides once unlocked.
    private func queueWhileLocked(_ params: [String: Any]) throws -> [String: Any] {
        let pipelineImport = try decode(params)
        for waiting in PipelineImportCoordinator.waitingImports()
        where Self.sourceKey(ofJSON: waiting.json) == pipelineImport.source.key {
            PipelineImportCoordinator.removeFromWaitingList(waiting.id)
        }
        let json = String(decoding: try JSONSerialization.data(withJSONObject: params, options: [.sortedKeys]), as: UTF8.self)
        try PipelineImportCoordinator.enqueueForReview(json: json, origin: .assistant)
        let count = pipelineImport.items.count
        return [
            "saved": [],
            "waitingForReview": count,
            "locked": true,
            "message": "Pipeline is locked, so nothing was read or saved. All \(count) items wait in Pipeline's review screen until the user unlocks it on their Mac. Tell the user; don't send them again.",
        ]
    }

    private func submitImport(_ params: [String: Any]) async throws -> [String: Any] {
        let pipelineImport = try decode(params)
        let plan = try PipelineImportService.plan(pipelineImport, in: context)
        let review = Self.reviewIndices(in: plan)
        let applyNow = Set(plan.items.map(\.index)).subtracting(review)

        let result = PipelineImportService.apply(plan, indices: applyNow, origin: .assistant, in: context)
        await PipelineImportCoordinator.finishApplying(result, in: context)

        var queueError: String?
        if !review.isEmpty {
            do {
                // Sending the same source again replaces its waiting entry instead of adding a second one.
                for waiting in PipelineImportCoordinator.waitingImports()
                where Self.sourceKey(ofJSON: waiting.json) == pipelineImport.source.key {
                    PipelineImportCoordinator.removeFromWaitingList(waiting.id)
                }
                let json = String(decoding: try JSONSerialization.data(withJSONObject: params, options: [.sortedKeys]), as: UTF8.self)
                try PipelineImportCoordinator.enqueueForReview(json: json, origin: .assistant, pendingIndices: review)
            } catch {
                queueError = error.localizedDescription
            }
        }

        let applications = try applicationsByID()
        let byIndex = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.index, $0) })
        func base(_ index: Int) -> [String: Any] {
            ["index": index, "type": byIndex[index]?.item.type.rawValue ?? ""]
        }

        let saved = result.applied.map { applied -> [String: Any] in
            var item = base(applied.index)
            item["application"] = applications[applied.applicationID].map(Self.reference) ?? ["id": applied.applicationID.uuidString]
            item["changes"] = applied.summary
            return item
        }
        let waiting = review.compactMap { byIndex[$0] }.map { planned -> [String: Any] in
            var item = describe(planned, applications: applications)
            item["why"] = Self.reviewReason(planned)
            return item
        }
        let skipped = result.skipped.filter { !review.contains($0.index) }.map { skipped -> [String: Any] in
            var item = base(skipped.index)
            item["reason"] = skipped.reason
            return item
        }
        let failed = result.failed.map { failed -> [String: Any] in
            var item = base(failed.index)
            item["reason"] = failed.reason
            return item
        }

        var message = "Saved \(saved.count) of \(plan.items.count)."
        if !waiting.isEmpty {
            message += queueError == nil
                ? " \(waiting.count) wait for the user to confirm in Pipeline's review screen; tell the user, don't send them again."
                : " \(waiting.count) need the user's review but couldn't be queued: \(queueError!)"
        }
        if !skipped.isEmpty { message += " \(skipped.count) skipped; see each reason." }
        if !failed.isEmpty { message += " \(failed.count) failed; see each reason." }

        return Self.compact([
            "message": message,
            "saved": saved,
            "waitingForReview": waiting,
            "skipped": skipped,
            "failed": failed,
            "reviewQueueError": queueError,
        ])
    }

    /// Items that wait for a person, plus those that belong to an application that waits.
    private static func reviewIndices(in plan: PipelineImportPlan) -> [Int] {
        var review: [Int] = []
        for planned in plan.items where planned.disposition == .ready {
            if planned.needsReview {
                review.append(planned.index)
            } else if case .createdByItem(let creator) = planned.target, review.contains(creator) {
                review.append(planned.index)
            }
        }
        return review
    }

    private func describe(_ planned: PlannedImportItem, applications: [UUID: JobApplication]) -> [String: Any] {
        var item: [String: Any] = ["index": planned.index, "type": planned.item.type.rawValue, "changes": planned.changes]
        switch planned.target {
        case .existing(let id, let reason):
            item["application"] = applications[id].map(Self.reference) ?? ["id": id.uuidString]
            item["matchedBy"] = reason.rawValue
        case .newApplication:
            item["application"] = "new"
        case .createdByItem(let creator):
            item["application"] = "the new application in items[\(creator)]"
        case .unmatched(let candidates):
            item["application"] = NSNull()
            item["candidates"] = candidates.compactMap { applications[$0] }.map(Self.reference)
        }
        return item
    }

    private func outcome(_ planned: PlannedImportItem, waitsForReview: Bool) -> String {
        switch planned.disposition {
        case .ready:
            return waitsForReview ? "waits for review: \(Self.reviewReason(planned))" : "saved at once"
        case .alreadyApplied(let date):
            return "skipped: already applied on \(Self.moment(date))"
        case .duplicateInterview:
            return "skipped: an interview within two hours of this one is already on the application"
        case .noChange:
            return "skipped: nothing would change"
        case .blocked(let reason):
            return "skipped: \(reason)"
        }
    }

    private static func reviewReason(_ planned: PlannedImportItem) -> String {
        switch planned.target {
        case .unmatched(let candidates):
            return candidates.isEmpty
                ? "Pipeline found no application for it; the user picks one."
                : "More than one application could be meant; the user picks one, or resend with match.applicationID."
        case .createdByItem:
            return "Its application waits for review."
        case .existing, .newApplication:
            return "Status changes, interviews and offers wait for the user to confirm."
        }
    }

    private func applicationsByID() throws -> [UUID: JobApplication] {
        let applications = try context.fetch(FetchDescriptor<JobApplication>())
        return Dictionary(applications.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Shapes

    private func summary(_ application: JobApplication) -> [String: Any] {
        var result = Self.reference(application)
        let last = application.sortedActivities.first
        for (key, value) in Self.compact([
            "status": Self.statusKey(application.status),
            "location": application.location.isEmpty ? nil : application.location,
            "jobURL": application.jobURL,
            "nextFollowUp": application.nextFollowUpDate.map(Self.day),
            "lastActivity": last.map { ["at": Self.moment($0.occurredAt), "title": $0.title] },
            "updatedAt": Self.moment(application.updatedAt),
        ]) {
            result[key] = value
        }
        return result
    }

    private static func reference(_ application: JobApplication) -> [String: Any] {
        ["id": application.id.uuidString, "company": application.companyName, "role": application.role]
    }

    /// The same keys the import format takes.
    private static func statusKey(_ status: ApplicationStatus) -> String {
        if case .custom(let name) = status { return name }
        return status.rawValue.lowercased()
    }

    private static func roleKey(_ role: ContactRole) -> String {
        switch role {
        case .recruiter: return "recruiter"
        case .hiringManager: return "hiringManager"
        case .interviewer: return "interviewer"
        case .referrer: return "referrer"
        case .other: return "other"
        }
    }

    private static func isOpen(_ application: JobApplication) -> Bool {
        application.status != .rejected && application.status != .archived
    }

    /// The same key `PipelineImportSource.key` gives, read without decoding the whole import.
    private static func sourceKey(ofJSON json: String) -> String? {
        let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
        guard let source = object?["source"] as? [String: Any],
              let kind = source["kind"] as? String, let ref = source["ref"] as? String else { return nil }
        return "\(kind.lowercased()):\(ref.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    private static func itemCount(in json: String) -> Int {
        let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
        return (object?["items"] as? [Any])?.count ?? 0
    }

    private static func folded(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func normalizedURL(_ value: String) -> String {
        var trimmed = folded(value)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        return trimmed
    }

    private static func clipped(_ value: String, _ limit: Int) -> String {
        value.count > limit ? String(value.prefix(limit)) + "…" : value
    }

    /// Drops nil values, so absent fields are left out of the reply rather than sent as null.
    private static func compact(_ values: [String: Any?]) -> [String: Any] {
        values.compactMapValues { $0 }
    }

    // MARK: - Dates, in the user's local time like the import format

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = format
        return formatter
    }

    private static func day(_ date: Date) -> String { formatter("yyyy-MM-dd").string(from: date) }

    private static func moment(_ date: Date) -> String { formatter("yyyy-MM-dd'T'HH:mm").string(from: date) }

    private static func dayOrMoment(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return parts.hour == 0 && parts.minute == 0 ? day(date) : moment(date)
    }

    // MARK: - Wire

    private struct Failure: Error {
        let code: PipelineBridgeErrorCode
        let message: String

        init(_ code: PipelineBridgeErrorCode, _ message: String) {
            self.code = code
            self.message = message
        }
    }

    /// Reads tool arguments strictly, as the tools' schemas promise.
    private struct Params {
        let values: [String: Any]

        init(_ values: [String: Any]) {
            self.values = values
        }

        func allow(_ keys: Set<String>) throws {
            let unknown = values.keys.filter { !keys.contains($0) }.sorted()
            guard unknown.isEmpty else {
                let allowed = keys.isEmpty ? "none" : keys.sorted().joined(separator: ", ")
                throw Failure(.invalidParams, "Unknown argument \(unknown.joined(separator: ", ")). Allowed: \(allowed).")
            }
        }

        func string(_ key: String) throws -> String? {
            guard let value = values[key], !(value is NSNull) else { return nil }
            guard let text = value as? String else { throw Failure(.invalidParams, "\(key) must be text.") }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        func limit(default value: Int, maximum: Int) throws -> Int {
            guard let raw = values["limit"], !(raw is NSNull) else { return value }
            guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.rounded() == number.doubleValue else {
                throw Failure(.invalidParams, "limit must be a whole number.")
            }
            return min(max(number.intValue, 1), maximum)
        }
    }

    private static func reply(id: Int?, result: [String: Any]) -> Data {
        encode(["id": id ?? NSNull(), "result": result])
    }

    private static func reply(id: Int?, failure: Failure) -> Data {
        encode(["id": id ?? NSNull(), "error": ["code": failure.code.rawValue, "message": failure.message]])
    }

    private static func encode(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]))
            ?? Data(#"{"error":{"code":"failed","message":"Couldn't encode the reply."}}"#.utf8)
    }
}
