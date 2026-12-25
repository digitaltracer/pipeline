import Foundation
import SwiftData

public enum PipelineImportMatchReason: String, Sendable {
    case applicationID
    case jobURL
    case contactEmail
    case companyAndRole
    case onlyOpenAtCompany
}

public enum PipelineImportTarget: Sendable, Equatable {
    case existing(UUID, reason: PipelineImportMatchReason)
    /// This item creates the application.
    case newApplication
    /// An earlier application item in the same import creates it.
    case createdByItem(Int)
    case unmatched(candidates: [UUID])

    public var existingApplicationID: UUID? {
        if case .existing(let id, _) = self { return id }
        return nil
    }

    public var isUnmatched: Bool {
        if case .unmatched = self { return true }
        return false
    }
}

public enum PipelineImportDisposition: Sendable, Equatable {
    case ready
    case alreadyApplied(Date)
    case duplicateInterview(activityID: UUID)
    case noChange
    case blocked(String)
}

public struct PlannedImportItem: Identifiable, Sendable, Equatable {
    public let index: Int
    public let item: PipelineImportItem
    public let target: PipelineImportTarget
    public let disposition: PipelineImportDisposition
    /// One line per change, for the review screen and the assistant's reply.
    public let changes: [String]
    public let needsReview: Bool

    public var id: Int { index }

    public var isApplicable: Bool {
        disposition == .ready && !target.isUnmatched
    }
}

public struct PipelineImportPlan: Sendable, Equatable {
    public let source: PipelineImportSource
    public let items: [PlannedImportItem]
}

public struct PipelineImportResult: Sendable, Equatable {
    public struct Applied: Sendable, Equatable {
        public let index: Int
        public let applicationID: UUID
        public let summary: String
    }

    public struct NotApplied: Sendable, Equatable {
        public let index: Int
        public let reason: String
    }

    public var applied: [Applied] = []
    public var skipped: [NotApplied] = []
    public var failed: [NotApplied] = []
    /// For the app to sync reminders after the import.
    public var touchedApplicationIDs: [UUID] = []
    /// For the app to push to Google Calendar, as it does for interviews added by hand.
    public var createdInterviewActivityIDs: [UUID] = []
    /// For the app to schedule task reminders.
    public var createdTaskIDs: [UUID] = []
}

/// Matches an import to applications, says what it would change, and applies it through the app's own rules.
@MainActor
public enum PipelineImportService {
    static let interviewDuplicateWindow: TimeInterval = 2 * 60 * 60

    /// Status, interview and offer items wait for a person; so does anything Pipeline couldn't match.
    public static func needsReview(_ type: PipelineImportItemType, target: PipelineImportTarget) -> Bool {
        if target.isUnmatched { return true }
        switch type {
        case .status, .interview, .offer:
            return true
        case .application, .contact, .activity, .followUp, .task:
            return false
        }
    }

    // MARK: - Plan

    /// Saves nothing. `targetOverrides` maps an item index to the application the user picked for it.
    public static func plan(
        _ pipelineImport: PipelineImport,
        targetOverrides: [Int: UUID] = [:],
        in context: ModelContext,
        calendar: Calendar = .current
    ) throws -> PipelineImportPlan {
        let applications = try context.fetch(FetchDescriptor<JobApplication>())
        let contacts = try context.fetch(FetchDescriptor<Contact>())
        let receipts = try receipts(forSourceKey: pipelineImport.source.key, in: context)

        var pendingNew: [(index: Int, match: PipelineImportMatch)] = []
        var planned: [PlannedImportItem] = []

        for (index, item) in pipelineImport.items.enumerated() {
            let target: PipelineImportTarget
            if let override = targetOverrides[index] {
                target = applications.contains(where: { $0.id == override })
                    ? .existing(override, reason: .applicationID)
                    : .unmatched(candidates: [])
            } else {
                target = resolveTarget(
                    match: item.effectiveMatch,
                    isApplicationItem: item.type == .application,
                    applications: applications,
                    contacts: contacts,
                    pendingNew: pendingNew
                )
            }
            if target == .newApplication {
                pendingNew.append((index, item.effectiveMatch))
            }

            let application = target.existingApplicationID.flatMap { id in applications.first { $0.id == id } }
            var (disposition, changes) = assess(item, application: application, contacts: contacts, calendar: calendar)

            if let receipt = receipts.first(where: { $0.itemKey == item.receiptKey }) {
                disposition = .alreadyApplied(receipt.appliedAt)
            } else if case .createdByItem(let creator) = target, planned[creator].disposition != .ready {
                disposition = .blocked("It belongs to the new application in items[\(creator)], which isn't being added.")
            }

            planned.append(PlannedImportItem(
                index: index,
                item: item,
                target: target,
                disposition: disposition,
                changes: changes,
                needsReview: needsReview(item.type, target: target)
            ))
        }

        return PipelineImportPlan(source: pipelineImport.source, items: planned)
    }

    // MARK: - Apply

    /// Applies ready items in order, saving after each one. `indices` limits it to the items the user kept.
    public static func apply(
        _ plan: PipelineImportPlan,
        indices: Set<Int>? = nil,
        origin: PipelineImportOrigin,
        in context: ModelContext,
        now: Date = Date()
    ) -> PipelineImportResult {
        var result = PipelineImportResult()
        var created: [Int: JobApplication] = [:]
        var touched: [UUID] = []
        let applications = (try? context.fetch(FetchDescriptor<JobApplication>())) ?? []
        var contacts = (try? context.fetch(FetchDescriptor<Contact>())) ?? []

        for planned in plan.items {
            if let indices, !indices.contains(planned.index) {
                result.skipped.append(.init(index: planned.index, reason: "Not selected."))
                continue
            }
            if let reason = skipReason(for: planned) {
                result.skipped.append(.init(index: planned.index, reason: reason))
                continue
            }

            let application: JobApplication?
            switch planned.target {
            case .existing(let id, _):
                application = applications.first { $0.id == id }
            case .newApplication:
                application = nil
            case .createdByItem(let creator):
                guard let creation = created[creator] else {
                    result.skipped.append(.init(index: planned.index, reason: "Its new application, items[\(creator)], wasn't added."))
                    continue
                }
                application = creation
            case .unmatched:
                continue
            }
            if planned.target != .newApplication, application == nil {
                result.failed.append(.init(index: planned.index, reason: "The application was deleted before the import was applied."))
                continue
            }

            let existingActivityIDs = Set((application?.activities ?? []).map(\.id))
            do {
                let outcome = try applyItem(
                    planned.item,
                    to: application,
                    contacts: &contacts,
                    in: context,
                    now: now
                )
                if planned.target == .newApplication {
                    created[planned.index] = outcome.application
                }
                // Covers the entries the app's own services record too, such as a status change.
                for activity in outcome.application.activities ?? [] where !existingActivityIDs.contains(activity.id) {
                    activity.importOrigin = origin
                }
                context.insert(PipelineImportReceipt(
                    sourceKey: plan.source.key,
                    itemKey: planned.item.receiptKey,
                    itemType: planned.item.type,
                    origin: origin,
                    applicationID: outcome.application.id,
                    summary: planned.changes.joined(separator: "; "),
                    sourceURL: plan.source.url,
                    appliedAt: now
                ))
                if context.hasChanges {
                    try context.save()
                }

                result.applied.append(.init(
                    index: planned.index,
                    applicationID: outcome.application.id,
                    summary: planned.changes.joined(separator: "; ")
                ))
                if !touched.contains(outcome.application.id) {
                    touched.append(outcome.application.id)
                }
                result.createdInterviewActivityIDs += outcome.interviewActivityIDs
                result.createdTaskIDs += outcome.taskIDs
            } catch {
                context.rollback()
                if planned.target == .newApplication {
                    created[planned.index] = nil
                }
                result.failed.append(.init(index: planned.index, reason: error.localizedDescription))
            }
        }

        result.touchedApplicationIDs = touched
        return result
    }

    private static func skipReason(for planned: PlannedImportItem) -> String? {
        switch planned.disposition {
        case .ready:
            break
        case .alreadyApplied(let date):
            return "Already applied on \(date.formatted(date: .abbreviated, time: .shortened))."
        case .duplicateInterview:
            return "This interview is already on the application's timeline."
        case .noChange:
            return "Nothing to change."
        case .blocked(let message):
            return message
        }
        if case .unmatched = planned.target {
            return "No matching application. Pick one in Pipeline."
        }
        return nil
    }

    // MARK: - Matching

    private static func resolveTarget(
        match: PipelineImportMatch,
        isApplicationItem: Bool,
        applications: [JobApplication],
        contacts: [Contact],
        pendingNew: [(index: Int, match: PipelineImportMatch)]
    ) -> PipelineImportTarget {
        if let id = match.applicationID {
            return applications.contains(where: { $0.id == id })
                ? .existing(id, reason: .applicationID)
                : .unmatched(candidates: [])
        }

        if let url = match.jobURL.map(PipelineImportText.normalizedURL), !url.isEmpty {
            if let found = applications.first(where: { $0.jobURL.map(PipelineImportText.normalizedURL) == url }) {
                return .existing(found.id, reason: .jobURL)
            }
            if let pending = pendingNew.first(where: { $0.match.jobURL.map(PipelineImportText.normalizedURL) == url }) {
                return .createdByItem(pending.index)
            }
        }

        if let email = match.contactEmail {
            var pool = unique(
                contacts
                    .filter { $0.email.map(PipelineImportText.folded) == email }
                    .flatMap(\.linkedApplications)
            )
            if let company = match.company {
                let atCompany = pool.filter { sameCompany($0.companyName, company) }
                if !atCompany.isEmpty { pool = atCompany }
            }
            if pool.count == 1 {
                return .existing(pool[0].id, reason: .contactEmail)
            }
            let open = pool.filter(isOpen)
            if open.count == 1 {
                return .existing(open[0].id, reason: .contactEmail)
            }
            if !pool.isEmpty, match.company == nil {
                return .unmatched(candidates: sortedIDs(pool))
            }
        }

        guard let company = match.company else {
            return isApplicationItem ? .newApplication : .unmatched(candidates: [])
        }

        let atCompany = applications.filter { sameCompany($0.companyName, company) }
        if let role = match.role {
            let exact = atCompany.filter { PipelineImportText.folded($0.role) == PipelineImportText.folded(role) }
            if exact.count == 1 {
                return .existing(exact[0].id, reason: .companyAndRole)
            }
            let openExact = exact.filter(isOpen)
            if openExact.count == 1 {
                return .existing(openExact[0].id, reason: .companyAndRole)
            }
            if exact.count > 1 {
                return .unmatched(candidates: sortedIDs(exact))
            }
            if let pending = pendingNew.first(where: { candidate in
                candidate.match.company.map { sameCompany($0, company) } == true
                    && candidate.match.role.map(PipelineImportText.folded) == PipelineImportText.folded(role)
            }) {
                return .createdByItem(pending.index)
            }
        }
        if isApplicationItem {
            return .newApplication
        }

        let pendingAtCompany = pendingNew.filter { candidate in
            candidate.match.company.map { sameCompany($0, company) } == true
        }
        if pendingAtCompany.count == 1 {
            return .createdByItem(pendingAtCompany[0].index)
        }
        let open = atCompany.filter(isOpen)
        if open.count == 1 {
            return .existing(open[0].id, reason: .onlyOpenAtCompany)
        }
        return .unmatched(candidates: sortedIDs(open.isEmpty ? atCompany : open))
    }

    private static func sameCompany(_ lhs: String, _ rhs: String) -> Bool {
        let left = CompanyProfile.normalizedName(from: lhs)
        return !left.isEmpty && left == CompanyProfile.normalizedName(from: rhs)
    }

    private static func isOpen(_ application: JobApplication) -> Bool {
        application.status != .rejected && application.status != .archived
    }

    private static func unique(_ applications: [JobApplication]) -> [JobApplication] {
        var seen = Set<UUID>()
        return applications.filter { seen.insert($0.id).inserted }
    }

    private static func sortedIDs(_ applications: [JobApplication]) -> [UUID] {
        applications.sorted { $0.updatedAt > $1.updatedAt }.map(\.id)
    }

    private static func receipts(forSourceKey key: String, in context: ModelContext) throws -> [PipelineImportReceipt] {
        try context.fetch(FetchDescriptor<PipelineImportReceipt>(predicate: #Predicate { $0.sourceKey == key }))
    }

    // MARK: - What would change

    private static func assess(
        _ item: PipelineImportItem,
        application: JobApplication?,
        contacts: [Contact],
        calendar: Calendar
    ) -> (PipelineImportDisposition, [String]) {
        switch item.payload {
        case .application(let fields):
            guard let application else {
                guard let company = fields.company, let role = fields.role else {
                    return (.blocked("A new application needs a company and a role."), [])
                }
                var lines = ["New application: \(company) · \(role)"]
                if let location = fields.location { lines.append("Location: \(location)") }
                if let salary = salaryText(fields) { lines.append("Salary: \(salary)") }
                if let deadline = fields.deadline { lines.append("Deadline: \(day(deadline, calendar))") }
                if fields.applyQueue == true { lines.append("Added to the apply queue") }
                return (.ready, lines)
            }
            let filled = fillableFields(fields, on: application)
            guard !filled.isEmpty else { return (.noChange, []) }
            return (.ready, ["Fill in: \(filled.joined(separator: ", "))"])

        case .status(let status, _):
            guard let from = application?.status else { return (.ready, ["Status: \(status.displayName)"]) }
            guard from != status else { return (.noChange, []) }
            return (.ready, ["Status: \(from.displayName) → \(status.displayName)"])

        case .interview(let fields):
            if let application, let duplicate = application.sortedInterviewActivities.first(where: {
                abs($0.occurredAt.timeIntervalSince(fields.scheduledAt)) <= interviewDuplicateWindow
            }) {
                return (.duplicateInterview(activityID: duplicate.id), [])
            }
            var line = "Interview: \(fields.stage?.displayName ?? "Interview"), \(moment(fields.scheduledAt, calendar))"
            if let minutes = fields.durationMinutes { line += ", \(minutes) min" }
            if !fields.with.isEmpty { line += ", with \(fields.with.joined(separator: ", "))" }
            return (.ready, [line])

        case .contact(let fields):
            let existing = existingContact(email: fields.email, name: fields.fullName, company: application?.companyName, in: contacts)
            if let application, let existing,
               let link = application.contactLinks?.first(where: { $0.contact?.id == existing.id }),
               link.role == fields.role,
               contactFillableFields(fields, on: existing).isEmpty {
                return (.noChange, [])
            }
            let state = existing == nil ? "new" : "already in Contacts"
            return (.ready, ["Contact: \(fields.fullName), \(fields.role.displayName) (\(state))"])

        case .activity(let fields):
            let label: String
            switch fields.kind {
            case .email: label = "Email logged"
            case .call: label = "Call logged"
            case .text: label = "Text logged"
            default: label = "Note added"
            }
            let detail = fields.subject ?? fields.summary ?? ""
            let shown = detail.count > 120 ? detail.prefix(119) + "…" : Substring(detail)
            return (.ready, ["\(label): \(shown)"])

        case .followUp(let date):
            let current = application?.nextFollowUpDate
            if current == date { return (.noChange, []) }
            guard let date else { return (.ready, ["Follow-up date cleared"]) }
            return (.ready, ["Follow-up: \(day(date, calendar))"])

        case .task(let fields):
            if let application, application.tasks?.contains(where: {
                !$0.isCompleted && PipelineImportText.folded($0.title) == PipelineImportText.folded(fields.title)
            }) == true {
                return (.noChange, [])
            }
            var line = "Task: \(fields.title)"
            if let due = fields.dueDate { line += ", due \(day(due, calendar))" }
            return (.ready, [line])

        case .offer(let fields):
            if let application, let currency = fields.currency, currency != application.currency, hasCompensationFigures(application) {
                return (.blocked("The offer is in \(currency.rawValue) but this application uses \(application.currency.rawValue). Change the application's currency in Pipeline first."), [])
            }
            let changes = offerChanges(fields, on: application)
            guard !changes.isEmpty else { return (.noChange, []) }
            return (.ready, ["Offer: \(changes.joined(separator: ", "))"])
        }
    }

    private static func fillableFields(_ fields: PipelineImportItem.ApplicationFields, on application: JobApplication) -> [String] {
        var names: [String] = []
        if fields.location != nil, application.location.isEmpty { names.append("location") }
        if fields.jobURL != nil, application.jobURL?.isEmpty ?? true { names.append("job link") }
        if fields.jobDescription != nil, application.jobDescription?.isEmpty ?? true { names.append("description") }
        if fields.salaryMin != nil || fields.salaryMax != nil,
           application.salaryMin == nil, application.salaryMax == nil {
            names.append("salary")
        }
        if fields.postedAt != nil, application.postedAt == nil { names.append("posted date") }
        if fields.deadline != nil, application.applicationDeadline == nil { names.append("deadline") }
        if fields.applyQueue == true, application.status == .saved, !application.isInApplyQueue {
            names.append("apply queue")
        }
        return names
    }

    private static func contactFillableFields(_ fields: PipelineImportItem.ContactFields, on contact: Contact) -> [String] {
        var names: [String] = []
        if fields.email != nil, contact.email?.isEmpty ?? true { names.append("email") }
        if fields.phone != nil, contact.phone?.isEmpty ?? true { names.append("phone") }
        if fields.title != nil, contact.title?.isEmpty ?? true { names.append("title") }
        if fields.linkedInURL != nil, contact.linkedInURL?.isEmpty ?? true { names.append("LinkedIn") }
        return names
    }

    private static func offerChanges(_ fields: PipelineImportItem.OfferFields, on application: JobApplication?) -> [String] {
        let currency = fields.currency ?? application?.currency ?? .usd
        func money(_ value: Int) -> String { "\(value.formatted()) \(currency.rawValue)" }
        var lines: [String] = []
        if let base = fields.base, base != application?.offerBaseCompensation { lines.append("base \(money(base))") }
        if let bonus = fields.bonus, bonus != application?.offerBonusCompensation { lines.append("bonus \(money(bonus))") }
        if let equity = fields.equity, equity != application?.offerEquityCompensation { lines.append("equity \(money(equity))") }
        if let pto = fields.paidTimeOff, pto != application?.offerPTOText { lines.append("time off \(pto)") }
        if let remote = fields.remotePolicy, remote != application?.offerRemotePolicyText { lines.append("remote \(remote)") }
        return lines
    }

    private static func hasCompensationFigures(_ application: JobApplication) -> Bool {
        [
            application.salaryMin, application.salaryMax,
            application.expectedSalaryMin, application.expectedSalaryMax,
            application.offerBaseCompensation, application.offerBonusCompensation, application.offerEquityCompensation
        ].contains { $0 != nil }
    }

    private static func salaryText(_ fields: PipelineImportItem.ApplicationFields) -> String? {
        let currency = (fields.currency ?? .usd).rawValue
        switch (fields.salaryMin, fields.salaryMax) {
        case let (low?, high?): return "\(low.formatted())–\(high.formatted()) \(currency)"
        case let (low?, nil): return "from \(low.formatted()) \(currency)"
        case let (nil, high?): return "up to \(high.formatted()) \(currency)"
        default: return nil
        }
    }

    private static func day(_ date: Date, _ calendar: Calendar) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    private static func moment(_ date: Date, _ calendar: Calendar) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    private static func existingContact(email: String?, name: String?, company: String?, in contacts: [Contact]) -> Contact? {
        if let email, let found = contacts.first(where: { $0.email.map(PipelineImportText.folded) == email }) {
            return found
        }
        guard let name, let key = Contact.normalizedLookupKey(name: name, companyName: company) else { return nil }
        return contacts.first { Contact.normalizedLookupKey(name: $0.fullName, companyName: $0.companyName) == key }
    }

    // MARK: - Applying one item

    private struct ItemOutcome {
        let application: JobApplication
        var interviewActivityIDs: [UUID] = []
        var taskIDs: [UUID] = []
    }

    private static func applyItem(
        _ item: PipelineImportItem,
        to target: JobApplication?,
        contacts: inout [Contact],
        in context: ModelContext,
        now: Date
    ) throws -> ItemOutcome {
        let checklist = ApplicationChecklistService()

        if case .application(let fields) = item.payload, target == nil {
            let cycle = try JobSearchCycleMigrationService.ensureActiveCycle(in: context, referenceDate: now)
            let application = makeApplication(fields, now: now)
            context.insert(application)
            application.assignCycle(cycle)
            _ = try? CompanyLinkingService.ensureCompanyLinked(for: application, in: context)
            try checklist.sync(for: application, trigger: .applicationCreated, in: context)
            ApplicationTimelineRecorderService.seedInitialHistory(for: application, occurredAt: now, in: context)
            return ItemOutcome(application: application)
        }

        guard let application = target else {
            throw PipelineImportApplyError.missingApplication
        }
        var outcome = ItemOutcome(application: application)

        switch item.payload {
        case .application(let fields):
            fillIn(fields, on: application, now: now)

        case .status(let status, let occurredAt):
            _ = try ApplicationStatusTransitionService.applyStatus(status, to: application, occurredAt: occurredAt ?? now, in: context)

        case .interview(let fields):
            let activity = ApplicationActivity(
                kind: .interview,
                occurredAt: fields.scheduledAt,
                notes: interviewNotes(fields),
                application: application,
                interviewStage: fields.stage,
                scheduledDurationMinutes: fields.durationMinutes
            )
            context.insert(activity)
            application.addActivity(activity)
            application.updateTimestamp()
            syncInterviewState(for: application, context: context)
            _ = try SmartFollowUpService.shared.refresh(application, in: context)
            try checklist.sync(for: application, trigger: .interviewLogged, in: context)
            outcome.interviewActivityIDs.append(activity.id)

        case .contact(let fields):
            let contact = upsertContact(fields, company: application.companyName, contacts: &contacts, in: context)
            link(contact, to: application, role: fields.role, updateRole: true, in: context)
            try checklist.sync(for: application, trigger: .contactsChanged, in: context)

        case .activity(let fields):
            let contact = existingContact(
                email: fields.contactEmail,
                name: fields.contactName,
                company: application.companyName,
                in: contacts
            )
            let activity = ApplicationActivity(
                kind: fields.kind,
                occurredAt: fields.occurredAt,
                notes: fields.summary,
                emailSubject: fields.kind == .email ? fields.subject : nil,
                application: application,
                contact: contact
            )
            context.insert(activity)
            application.addActivity(activity)
            application.updateTimestamp()
            if let contact {
                link(contact, to: application, role: fields.kind == .note ? .other : .recruiter, updateRole: false, in: context)
            }
            try checklist.sync(for: application, trigger: .statusChanged, in: context)

        case .followUp(let date):
            let previous = application.nextFollowUpDate
            try SmartFollowUpService.shared.applyManualFollowUpDate(date, for: application, in: context)
            ApplicationTimelineRecorderService.recordFollowUpChange(
                for: application,
                from: previous,
                to: application.nextFollowUpDate,
                occurredAt: now,
                in: context
            )

        case .task(let fields):
            let task = ApplicationTask(title: fields.title, notes: fields.notes, dueDate: fields.dueDate, application: application)
            context.insert(task)
            application.addTask(task)
            application.updateTimestamp()
            outcome.taskIDs.append(task.id)

        case .offer(let fields):
            if let currency = fields.currency, !hasCompensationFigures(application) {
                application.currency = currency
            }
            application.setOfferCompensation(
                base: fields.base ?? application.offerBaseCompensation,
                bonus: fields.bonus ?? application.offerBonusCompensation,
                equity: fields.equity ?? application.offerEquityCompensation
            )
            if let pto = fields.paidTimeOff {
                application.setOfferPTO(text: pto, score: application.offerPTOScore)
            }
            if let remote = fields.remotePolicy {
                application.setOfferRemotePolicy(text: remote, score: application.offerRemotePolicyScore)
            }
        }

        return outcome
    }

    private static func makeApplication(_ fields: PipelineImportItem.ApplicationFields, now: Date) -> JobApplication {
        let queued = fields.applyQueue ?? false
        return JobApplication(
            companyName: fields.company ?? "",
            role: fields.role ?? "",
            location: fields.location ?? "",
            jobURL: fields.jobURL,
            jobDescription: fields.jobDescription,
            status: .saved,
            source: fields.jobSource ?? .jobPortal,
            platform: Platform.resolve(rawPlatform: fields.platform, url: fields.jobURL ?? ""),
            currency: fields.currency ?? .usd,
            salaryMin: fields.salaryMin,
            salaryMax: fields.salaryMax,
            isInApplyQueue: queued,
            queuedAt: queued ? now : nil,
            postedAt: fields.postedAt,
            applicationDeadline: fields.deadline
        )
    }

    /// Only empty fields are filled; nothing the user entered is overwritten.
    private static func fillIn(_ fields: PipelineImportItem.ApplicationFields, on application: JobApplication, now: Date) {
        if let location = fields.location, application.location.isEmpty {
            application.location = location
        }
        if let jobURL = fields.jobURL, application.jobURL?.isEmpty ?? true {
            application.jobURL = jobURL
        }
        if let description = fields.jobDescription, application.jobDescription?.isEmpty ?? true {
            application.jobDescription = description
        }
        if fields.salaryMin != nil || fields.salaryMax != nil,
           application.salaryMin == nil, application.salaryMax == nil {
            if let currency = fields.currency, !hasCompensationFigures(application) {
                application.currency = currency
            }
            application.setSalaryRange(min: fields.salaryMin, max: fields.salaryMax)
        }
        if let postedAt = fields.postedAt, application.postedAt == nil {
            application.setPostedAt(postedAt)
        }
        if let deadline = fields.deadline, application.applicationDeadline == nil {
            application.setApplicationDeadline(deadline)
        }
        if fields.applyQueue == true, application.status == .saved, !application.isInApplyQueue {
            application.setApplyQueue(true)
        }
        application.updateTimestamp()
    }

    private static func interviewNotes(_ fields: PipelineImportItem.InterviewFields) -> String? {
        var lines: [String] = []
        if !fields.with.isEmpty { lines.append("With: \(fields.with.joined(separator: ", "))") }
        if let location = fields.location { lines.append("Where: \(location)") }
        if let notes = fields.notes { lines.append(notes) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Same rule as an interview added by hand: the latest stage shows, and a saved or applied job moves to interviewing.
    private static func syncInterviewState(for application: JobApplication, context: ModelContext) {
        let latestStage = application.sortedActivities
            .filter { $0.kind == .interview }
            .compactMap(\.interviewStage)
            .sorted { $0.sortOrder > $1.sortOrder }
            .first

        application.interviewStage = latestStage

        if latestStage != nil, application.status == .saved || application.status == .applied {
            let previousStatus = application.status
            application.status = .interviewing
            ApplicationTimelineRecorderService.recordStatusChange(
                for: application,
                from: previousStatus,
                to: application.status,
                in: context
            )
        }
    }

    private static func upsertContact(
        _ fields: PipelineImportItem.ContactFields,
        company: String,
        contacts: inout [Contact],
        in context: ModelContext
    ) -> Contact {
        if let existing = existingContact(email: fields.email, name: fields.fullName, company: company, in: contacts) {
            if existing.email?.isEmpty ?? true { existing.email = fields.email }
            if existing.phone?.isEmpty ?? true { existing.phone = fields.phone }
            if existing.title?.isEmpty ?? true { existing.title = fields.title }
            if existing.linkedInURL?.isEmpty ?? true { existing.linkedInURL = fields.linkedInURL }
            existing.mergeCompanyNameIfMissing(company)
            existing.updateTimestamp()
            return existing
        }

        let contact = Contact(
            fullName: fields.fullName,
            email: fields.email,
            phone: fields.phone,
            companyName: company,
            title: fields.title,
            linkedInURL: fields.linkedInURL
        )
        context.insert(contact)
        contacts.append(contact)
        return contact
    }

    /// The first person linked to an application becomes its primary contact, as when linked by hand.
    private static func link(
        _ contact: Contact,
        to application: JobApplication,
        role: ContactRole,
        updateRole: Bool,
        in context: ModelContext
    ) {
        if let existing = application.contactLinks?.first(where: { $0.contact?.id == contact.id }) {
            if updateRole, existing.role != role {
                existing.role = role
                existing.updateTimestamp()
                application.updateTimestamp()
            }
            return
        }

        let link = ApplicationContactLink(
            application: application,
            contact: contact,
            role: role,
            isPrimary: application.primaryContactLink == nil
        )
        context.insert(link)
        application.addContactLink(link)
        contact.mergeCompanyNameIfMissing(application.companyName)
        contact.updateTimestamp()
    }
}

enum PipelineImportApplyError: LocalizedError {
    case missingApplication

    var errorDescription: String? {
        switch self {
        case .missingApplication:
            return "No application to apply this to."
        }
    }
}
