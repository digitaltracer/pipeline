import Foundation
import SwiftData
import Testing
@testable import PipelineKit

private let kolkata: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
    return calendar
}()

private let recruiterReply = """
{
  "pipelineImport": 1,
  "source": { "kind": "email", "ref": "18c2f0a9b1e4d7aa", "receivedAt": "2026-12-08T10:42" },
  "items": [
    { "type": "status", "match": { "company": "Acme", "role": "Senior iOS Engineer" },
      "status": "interviewing", "occurredAt": "2026-12-08", "evidence": "We'd love to set up a call with the team" },
    { "type": "interview", "match": { "company": "Acme" },
      "stage": "phoneScreen", "scheduledAt": "2026-12-11T15:00", "durationMinutes": 30, "with": ["Priya Shah"],
      "evidence": "Does Thursday at 3 pm work?" },
    { "type": "contact", "match": { "company": "Acme" },
      "fullName": "Priya Shah", "email": "Priya@Acme.com", "title": "Technical Recruiter", "role": "recruiter" },
    { "type": "activity", "match": { "company": "Acme" },
      "kind": "email", "occurredAt": "2026-12-08T10:42", "subject": "Next steps", "summary": "Invited to a phone screen.",
      "contactEmail": "priya@acme.com" }
  ]
}
"""

@MainActor
private func makeContext() throws -> ModelContext {
    ModelContext(try SharedContainer.makeInMemoryModelContainer())
}

@MainActor
@discardableResult
private func insertApplication(
    _ company: String,
    _ role: String,
    status: ApplicationStatus = .applied,
    jobURL: String? = nil,
    in context: ModelContext
) throws -> JobApplication {
    let application = JobApplication(companyName: company, role: role, location: "", jobURL: jobURL, status: status)
    context.insert(application)
    try context.save()
    return application
}

private func decode(_ json: String, customStatuses: [String] = []) throws -> PipelineImport {
    try PipelineImportDecoder.decode(
        text: json,
        options: PipelineImportDecodingOptions(customStatuses: customStatuses, calendar: kolkata)
    )
}

private func issues(_ json: String, customStatuses: [String] = []) -> [String] {
    do {
        _ = try decode(json, customStatuses: customStatuses)
        return []
    } catch let error as PipelineImportDecodingError {
        return error.issues.map(\.description)
    } catch {
        return ["unexpected: \(error)"]
    }
}

private func wrap(_ items: String, ref: String = "m1") -> String {
    #"{"pipelineImport": 1, "source": {"kind": "email", "ref": "\#(ref)"}, "items": [\#(items)]}"#
}

// MARK: - Decoding

@Test func decodesARecruiterReply() throws {
    let decoded = try decode(recruiterReply)

    #expect(decoded.source.key == "email:18c2f0a9b1e4d7aa")
    #expect(decoded.items.map(\.type) == [.status, .interview, .contact, .activity])

    guard case .interview(let interview) = decoded.items[1].payload else {
        Issue.record("Expected an interview")
        return
    }
    #expect(interview.stage == .phoneScreen)
    let parts = kolkata.dateComponents([.year, .month, .day, .hour, .minute], from: interview.scheduledAt)
    #expect(parts == DateComponents(year: 2026, month: 12, day: 11, hour: 15, minute: 0))

    guard case .contact(let contact) = decoded.items[2].payload else {
        Issue.record("Expected a contact")
        return
    }
    #expect(contact.email == "priya@acme.com")
    #expect(contact.role == .recruiter)
}

@Test func findsTheImportInsideProseAndAFence() throws {
    let reply = "Here is the update for Pipeline:\n```json\n\(recruiterReply)\n```\nLet me know if anything is off."
    #expect(try decode(reply).items.count == 4)
}

@Test func refusesUnknownFieldsByPath() {
    let found = issues(wrap(#"{"type": "task", "match": {"company": "Acme"}, "title": "Prep", "priority": "high"}"#))
    #expect(found.count == 1)
    #expect(found.first?.hasPrefix("items[0].priority: isn't a field here.") == true)
}

@Test func refusesAWrongVersionAndAMissingSource() {
    let found = issues(#"{"pipelineImport": 2, "items": [{"type": "note"}]}"#)
    #expect(found.contains { $0.hasPrefix("pipelineImport: must be 1") })
    #expect(found.contains("source: is required."))
    #expect(found.contains { $0.hasPrefix("items[0].type: \"note\" isn't allowed.") })
}

@Test func statusMustBeBuiltInOrTheUsersOwn() throws {
    let item = #"{"type": "status", "match": {"company": "Acme"}, "status": "On hold", "evidence": "Pausing the search"}"#
    #expect(issues(wrap(item)).first?.contains("isn't a status in Pipeline") == true)

    let decoded = try decode(wrap(item), customStatuses: ["On Hold"])
    #expect(decoded.items.first?.payload == .status(.custom("On Hold"), occurredAt: nil))
}

@Test func interviewNeedsATimeAndEvidence() {
    let found = issues(wrap(#"{"type": "interview", "match": {"company": "Acme"}, "scheduledAt": "2026-12-11"}"#))
    #expect(found.contains("items[0].scheduledAt: needs a time, like 2026-12-11T15:00."))
    #expect(found.contains { $0.hasPrefix("items[0].evidence: is required for an interview") })
}

@Test func itemsOtherThanApplicationsNeedAMatch() {
    let found = issues(wrap(#"{"type": "task", "title": "Send portfolio"}"#))
    #expect(found.first?.hasPrefix("items[0].match: is needed") == true)
}

@Test func refusesWrongTypes() {
    let found = issues(wrap(#"{"type": "application", "company": "Acme", "role": "iOS", "salary": {"min": "150k"}, "applyQueue": "yes"}"#))
    #expect(found.contains("items[0].salary.min: must be a whole number, like 150000."))
    #expect(found.contains("items[0].applyQueue: must be true or false."))
}

@Test func readsLocalDaysTimesAndExplicitOffsets() throws {
    let day = try #require(PipelineImportDate.parse("2026-12-11", calendar: kolkata))
    #expect(!day.hasTime)
    #expect(kolkata.component(.day, from: day.date) == 11)

    let utc = try #require(PipelineImportDate.parse("2026-12-11T09:30:00Z", calendar: kolkata))
    #expect(kolkata.component(.hour, from: utc.date) == 15)

    let noSeconds = try #require(PipelineImportDate.parse("2026-12-11T09:00-08:00", calendar: kolkata))
    #expect(kolkata.dateComponents([.day, .hour, .minute], from: noSeconds.date) == DateComponents(day: 11, hour: 22, minute: 30))

    #expect(PipelineImportDate.parse("11/12/2026", calendar: kolkata) == nil)
    #expect(PipelineImportDate.parse("2026-02-30", calendar: kolkata) == nil)
}

// MARK: - Matching

@Test @MainActor func matchesByJobURLIgnoringATrailingSlash() throws {
    let context = try makeContext()
    let target = try insertApplication("Acme", "iOS Engineer", jobURL: "https://jobs.acme.com/123", in: context)
    try insertApplication("Acme", "Android Engineer", in: context)

    let plan = try PipelineImportService.plan(
        decode(wrap(#"{"type": "task", "match": {"jobURL": "https://jobs.acme.com/123/"}, "title": "Prep"}"#)),
        in: context
    )
    #expect(plan.items[0].target == .existing(target.id, reason: .jobURL))
}

@Test @MainActor func matchesByARecruitersEmail() throws {
    let context = try makeContext()
    let application = try insertApplication("Globex", "Staff Engineer", in: context)
    let contact = Contact(fullName: "Sam Lee", email: "sam@globex.com", companyName: "Globex")
    context.insert(contact)
    let link = ApplicationContactLink(application: application, contact: contact, role: .recruiter, isPrimary: true)
    context.insert(link)
    application.addContactLink(link)
    try context.save()

    let plan = try PipelineImportService.plan(
        decode(wrap(#"{"type": "followUp", "match": {"contactEmail": "SAM@globex.com"}, "date": "2026-12-15"}"#)),
        in: context
    )
    #expect(plan.items[0].target == .existing(application.id, reason: .contactEmail))
}

@Test @MainActor func fallsBackToTheOnlyOpenApplicationAtTheCompany() throws {
    let context = try makeContext()
    let open = try insertApplication("Acme Inc.", "Senior iOS Engineer", in: context)
    try insertApplication("Acme", "Designer", status: .rejected, in: context)

    let plan = try PipelineImportService.plan(
        decode(wrap(#"{"type": "task", "match": {"company": "ACME", "role": "iOS Engineer"}, "title": "Prep"}"#)),
        in: context
    )
    #expect(plan.items[0].target == .existing(open.id, reason: .onlyOpenAtCompany))
}

@Test @MainActor func leavesAmbiguousMatchesForThePerson() throws {
    let context = try makeContext()
    let first = try insertApplication("Acme", "iOS Engineer", in: context)
    let second = try insertApplication("Acme", "Android Engineer", in: context)

    let plan = try PipelineImportService.plan(
        decode(wrap(#"{"type": "task", "match": {"company": "Acme"}, "title": "Prep"}"#)),
        in: context
    )
    guard case .unmatched(let candidates) = plan.items[0].target else {
        Issue.record("Expected unmatched, got \(plan.items[0].target)")
        return
    }
    #expect(Set(candidates) == [first.id, second.id])
    #expect(plan.items[0].needsReview)
    #expect(!plan.items[0].isApplicable)
}

@Test @MainActor func laterItemsAttachToAnApplicationTheImportCreates() throws {
    let context = try makeContext()
    try insertApplication("Acme", "Designer", in: context)

    let plan = try PipelineImportService.plan(decode(wrap("""
        {"type": "application", "company": "Acme", "role": "iOS Engineer", "jobURL": "https://acme.com/jobs/9"},
        {"type": "task", "match": {"company": "Acme"}, "title": "Tailor resume"}
        """)), in: context)

    #expect(plan.items[0].target == .newApplication)
    #expect(plan.items[1].target == .createdByItem(0))
}

// MARK: - Applying

@Test @MainActor func appliesARecruiterReplyThroughTheAppsRules() throws {
    let context = try makeContext()
    let application = try insertApplication("Acme", "Senior iOS Engineer", status: .applied, in: context)

    let plan = try PipelineImportService.plan(decode(recruiterReply), in: context, calendar: kolkata)
    #expect(plan.items.allSatisfy { $0.isApplicable })
    #expect(plan.items.map { $0.needsReview } == [true, true, false, false])
    #expect(plan.items[0].changes == ["Status: Applied → Interviewing"])

    let result = PipelineImportService.apply(plan, origin: .paste, in: context)
    #expect(result.applied.count == 4)
    #expect(result.failed.isEmpty)
    #expect(result.touchedApplicationIDs == [application.id])
    #expect(result.createdInterviewActivityIDs.count == 1)

    #expect(application.status == .interviewing)
    #expect(application.interviewStage == .phoneScreen)
    #expect(application.sortedActivities.contains { $0.kind == .statusChange && $0.toStatus == .interviewing })

    let interview = try #require(application.sortedInterviewActivities.first)
    #expect(interview.scheduledDurationMinutes == 30)
    #expect(interview.notes == "With: Priya Shah")

    let primary = try #require(application.primaryContactLink)
    #expect(primary.contact?.fullName == "Priya Shah")
    #expect(primary.role == .recruiter)

    let email = try #require(application.sortedActivities.first { $0.kind == .email })
    #expect(email.emailSubject == "Next steps")
    #expect(email.emailBodySnapshot == nil)
    #expect(email.contact?.email == "priya@acme.com")

    let receipts = try context.fetch(FetchDescriptor<PipelineImportReceipt>())
    #expect(receipts.count == 4)
    #expect(receipts.allSatisfy { $0.origin == .paste && $0.applicationID == application.id })
}

@Test @MainActor func theSameImportTwiceChangesNothing() throws {
    let context = try makeContext()
    let application = try insertApplication("Acme", "Senior iOS Engineer", in: context)
    let pipelineImport = try decode(recruiterReply)

    _ = PipelineImportService.apply(try PipelineImportService.plan(pipelineImport, in: context), origin: .assistant, in: context)
    let activityCount = application.sortedActivities.count

    let second = try PipelineImportService.plan(pipelineImport, in: context)
    #expect(second.items.allSatisfy {
        if case .alreadyApplied = $0.disposition { return true }
        return false
    })
    let result = PipelineImportService.apply(second, origin: .assistant, in: context)
    #expect(result.applied.isEmpty)
    #expect(result.skipped.count == 4)
    #expect(application.sortedActivities.count == activityCount)
    #expect(try context.fetch(FetchDescriptor<Contact>()).count == 1)
}

@Test @MainActor func createsANewApplicationWithItsItems() throws {
    let context = try makeContext()
    let plan = try PipelineImportService.plan(decode(wrap("""
        {"type": "application", "company": "Initech", "role": "Platform Engineer", "location": "Remote",
         "jobURL": "https://initech.com/careers/42", "salary": {"min": 150000, "max": 180000, "currency": "USD"},
         "deadline": "2026-12-20", "applyQueue": true},
        {"type": "task", "match": {"jobURL": "https://initech.com/careers/42"}, "title": "Ask Sam for a referral", "dueDate": "2026-12-12"}
        """)), in: context, calendar: kolkata)

    #expect(plan.items[0].changes.first == "New application: Initech · Platform Engineer")
    let result = PipelineImportService.apply(plan, origin: .file, in: context)
    #expect(result.applied.count == 2)

    let application = try #require(try context.fetch(FetchDescriptor<JobApplication>()).first)
    #expect(application.status == .saved)
    #expect(application.isInApplyQueue)
    #expect(application.salaryMin == 150000)
    #expect(application.company?.name == "Initech")
    #expect(application.tasks?.contains { $0.title == "Ask Sam for a referral" } == true)
    #expect(result.createdTaskIDs.count == 1)
}

@Test @MainActor func fillingInNeverOverwrites() throws {
    let context = try makeContext()
    let application = try insertApplication("Acme", "iOS Engineer", jobURL: "https://acme.com/1", in: context)
    application.location = "Berlin"
    try context.save()

    let plan = try PipelineImportService.plan(decode(wrap("""
        {"type": "application", "jobURL": "https://acme.com/1", "company": "Acme", "role": "iOS Engineer",
         "location": "Remote", "jobDescription": "Build the app."}
        """)), in: context)
    #expect(plan.items[0].changes == ["Fill in: description"])

    _ = PipelineImportService.apply(plan, origin: .paste, in: context)
    #expect(application.location == "Berlin")
    #expect(application.jobDescription == "Build the app.")
}

@Test @MainActor func anInterviewNearOneOnTheTimelineIsNotAddedAgain() throws {
    let context = try makeContext()
    let application = try insertApplication("Acme", "iOS Engineer", status: .interviewing, in: context)
    let scheduled = try #require(PipelineImportDate.parse("2026-12-11T15:00", calendar: kolkata)?.date)
    let existing = ApplicationActivity(kind: .interview, occurredAt: scheduled.addingTimeInterval(30 * 60), application: application)
    context.insert(existing)
    application.addActivity(existing)
    try context.save()

    let plan = try PipelineImportService.plan(decode(wrap("""
        {"type": "interview", "match": {"company": "Acme"}, "scheduledAt": "2026-12-11T15:00", "evidence": "See you Thursday"}
        """)), in: context)
    #expect(plan.items[0].disposition == .duplicateInterview(activityID: existing.id))
}

@Test @MainActor func anOfferInAnotherCurrencyIsBlocked() throws {
    let context = try makeContext()
    let application = try insertApplication("Acme", "iOS Engineer", status: .offered, in: context)
    application.setSalaryRange(min: 100000, max: 120000)
    try context.save()

    let plan = try PipelineImportService.plan(decode(wrap("""
        {"type": "offer", "match": {"company": "Acme"}, "currency": "EUR", "base": 110000, "evidence": "Base salary of €110,000"}
        """)), in: context)
    guard case .blocked(let message) = plan.items[0].disposition else {
        Issue.record("Expected blocked, got \(plan.items[0].disposition)")
        return
    }
    #expect(message.contains("EUR"))
}

@Test @MainActor func setsAndClearsTheFollowUpWithTimelineEntries() throws {
    let context = try makeContext()
    let application = try insertApplication("Acme", "iOS Engineer", in: context)

    let set = try PipelineImportService.plan(decode(wrap(#"{"type": "followUp", "match": {"company": "Acme"}, "date": "2026-12-15"}"#)), in: context, calendar: kolkata)
    _ = PipelineImportService.apply(set, origin: .paste, in: context)
    let followUp = try #require(application.nextFollowUpDate)
    #expect(kolkata.dateComponents([.day, .hour], from: followUp) == DateComponents(day: 15, hour: 9))

    let clear = try PipelineImportService.plan(decode(wrap(#"{"type": "followUp", "match": {"company": "Acme"}, "date": null}"#, ref: "m2")), in: context)
    #expect(clear.items[0].changes == ["Follow-up date cleared"])
    _ = PipelineImportService.apply(clear, origin: .paste, in: context)
    #expect(application.nextFollowUpDate == nil)
    #expect(application.sortedActivities.filter { $0.kind == .followUp }.count == 2)
}

@Test @MainActor func anOpenTaskWithTheSameTitleIsNotAddedAgain() throws {
    let context = try makeContext()
    let application = try insertApplication("Acme", "iOS Engineer", in: context)
    let task = ApplicationTask(title: "Send portfolio", application: application)
    context.insert(task)
    application.addTask(task)
    try context.save()

    let plan = try PipelineImportService.plan(decode(wrap(#"{"type": "task", "match": {"company": "Acme"}, "title": "send  portfolio"}"#)), in: context)
    #expect(plan.items[0].disposition == .noChange)
}

@Test @MainActor func unselectedItemsAndTheirDependantsAreSkipped() throws {
    let context = try makeContext()
    let plan = try PipelineImportService.plan(decode(wrap("""
        {"type": "application", "company": "Hooli", "role": "SRE"},
        {"type": "task", "match": {"company": "Hooli", "role": "SRE"}, "title": "Read the job post"}
        """)), in: context)

    let result = PipelineImportService.apply(plan, indices: [1], origin: .paste, in: context)
    #expect(result.applied.isEmpty)
    #expect(result.skipped.map { $0.index } == [0, 1])
    #expect(try context.fetch(FetchDescriptor<JobApplication>()).isEmpty)
}

@Test @MainActor func aReviewerCanPointAnItemAtAnotherApplication() throws {
    let context = try makeContext()
    try insertApplication("Acme", "iOS Engineer", in: context)
    let chosen = try insertApplication("Acme", "Android Engineer", in: context)
    let pipelineImport = try decode(wrap(#"{"type": "task", "match": {"company": "Acme"}, "title": "Prep"}"#))

    let plan = try PipelineImportService.plan(pipelineImport, targetOverrides: [0: chosen.id], in: context)
    #expect(plan.items[0].target == .existing(chosen.id, reason: .applicationID))
    let result = PipelineImportService.apply(plan, origin: .paste, in: context)
    #expect(result.applied.first?.applicationID == chosen.id)
}

@Test @MainActor func marksEveryTimelineEntryTheImportAdded() throws {
    let context = try makeContext()
    let application = try insertApplication("Acme", "Senior iOS Engineer", status: .applied, in: context)
    let byHand = ApplicationActivity(kind: .note, notes: "Liked the team page.", application: application)
    context.insert(byHand)
    application.addActivity(byHand)
    try context.save()

    let plan = try PipelineImportService.plan(decode(recruiterReply), in: context, calendar: kolkata)
    _ = PipelineImportService.apply(plan, origin: .assistant, in: context)

    let imported = application.sortedActivities.filter { $0.id != byHand.id }
    #expect(imported.count >= 3)
    #expect(imported.allSatisfy { $0.importOrigin == .assistant })
    #expect(imported.contains { $0.kind == .statusChange && $0.isSystemGenerated })
    #expect(byHand.importOrigin == nil)
}

@Test @MainActor func marksTheHistoryOfANewApplication() throws {
    let context = try makeContext()
    let plan = try PipelineImportService.plan(decode(wrap("""
        {"type": "application", "company": "Initech", "role": "Platform Engineer"},
        {"type": "status", "match": {"company": "Initech", "role": "Platform Engineer"}, "status": "applied", "evidence": "Thanks for applying"}
        """)), in: context)
    _ = PipelineImportService.apply(plan, origin: .file, in: context)

    let application = try #require(try context.fetch(FetchDescriptor<JobApplication>()).first)
    #expect(!application.sortedActivities.isEmpty)
    #expect(application.sortedActivities.allSatisfy { $0.importOrigin == .file })
}

// MARK: - Waiting list

@Test func theWaitingListKeepsOnlyItemsStillPending() throws {
    let defaults = try #require(UserDefaults(suiteName: "PendingPipelineImportTests-\(UUID().uuidString)"))
    let pending = PendingPipelineImport(json: recruiterReply, origin: .assistant, pendingIndices: [0, 1])
    try PendingPipelineImportService.enqueue(pending, in: defaults)
    #expect(PendingPipelineImportService.loadAll(in: defaults).first?.origin == .assistant)

    try PendingPipelineImportService.setPendingIndices([1], for: pending.id, in: defaults)
    #expect(PendingPipelineImportService.load(id: pending.id, in: defaults)?.pendingIndices == [1])

    try PendingPipelineImportService.setPendingIndices([], for: pending.id, in: defaults)
    #expect(PendingPipelineImportService.loadAll(in: defaults).isEmpty)
}
