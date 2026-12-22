import Foundation
import Testing
@testable import PipelineKit

private let requirement = "- Five years of Go and “production” Kubernetes, with on-call shared across the team.\n"
private let posting = "About the role\n\nYou will own the ledger behind card payments.\n\n"
    + String(repeating: requirement, count: 60)
    + "\nWe offer 30 days of holiday and a yearly learning budget."
private let page = "Acme careers\nHome\nJobs\nSign in\n\n" + posting + "\n\nSimilar jobs\nStaff Engineer\nCookie settings"

private func reply(start: String, end: String, company: String = "Acme", role: String = "Backend Engineer", description: String = "") -> String {
    let object = [
        "companyName": company, "role": role, "location": "Remote",
        "descriptionStart": start, "descriptionEnd": end, "jobDescription": description
    ]
    return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
}

@Test func parsedJobKeepsTheWholePostingWordForWord() throws {
    let parsed = try AIResponseParser.parseJobData(
        from: reply(start: "About the role You will own the ledger", end: "30 days of holiday and a yearly learning budget"),
        sourceText: page
    )
    #expect(posting.count > 4_000)
    #expect(parsed.jobDescription == posting)
}

@Test func postingIsFoundWhenTheModelChangesPunctuationAndCase() {
    let cut = JobPostingText.posting(
        in: page,
        start: "ABOUT THE ROLE: you will own the “ledger”",
        end: "holiday, and a yearly – learning budget."
    )
    #expect(cut == posting)
}

@Test func closingWordsAreTakenFromTheirLastPlace() {
    let cut = JobPostingText.posting(in: page, start: "About the role", end: "with on-call shared across the team")
    #expect(cut.components(separatedBy: "Kubernetes").count == 61)
}

@Test func wholePageIsKeptWhenTheOpeningWordsAreNotInIt() throws {
    let parsed = try AIResponseParser.parseJobData(
        from: reply(start: "These words are not on the page", end: "nor these", description: "A short summary."),
        sourceText: page
    )
    #expect(parsed.jobDescription == page)
    #expect(JobPostingText.posting(in: page, start: "", end: "") == page)
}

@Test func aCutTooShortToBeAPostingFallsBackToThePage() {
    #expect(JobPostingText.posting(in: page, start: "Similar jobs", end: "Staff Engineer") == page)
}

@Test func aPageWithoutAPostingGivesNoDescription() throws {
    let parsed = try AIResponseParser.parseJobData(
        from: reply(start: "", end: "", company: "", role: "").replacingOccurrences(of: "Remote", with: ""),
        sourceText: "Sign in to see this job. Join now. Forgot password?"
    )
    #expect(!parsed.hasMeaningfulContent)
}

@Test func aDescriptionReadFromAnAttachmentIsKept() throws {
    let json = reply(start: "", end: "", description: "The posting as written in the attached PDF.")
    let attached = try AIResponseParser.parseJobData(from: json, sourceText: "See the attached PDF.", hasAttachments: true)
    #expect(attached.jobDescription == "The posting as written in the attached PDF.")
    let plain = try AIResponseParser.parseJobData(from: json, sourceText: page)
    #expect(plain.jobDescription == page)
}

@Test func pageTextKeepsLineBreaksAndMoreThanTheOldLimit() {
    let items = (1...900).map { "<li>Requirement number \($0) for this role</li>" }.joined()
    let text = BasicWebContentProvider.stripHTML("<html><script>var a = 1</script><h1>Backend Engineer</h1><p>R&amp;D team</p><ul>\(items)</ul></html>")
    #expect(text.hasPrefix("Backend Engineer\n\nR&D team"))
    #expect(text.contains("\n• Requirement number 900 for this role"))
    #expect(text.count > 15_000)
    #expect(BasicWebContentProvider.stripHTML(String(repeating: "word ", count: 20_000)).count == Constants.Limits.webContentMaxLength)
}

@Test func parsingPromptAsksForMarkersAndNoSummary() {
    #expect(!AIServicePrompts.jobParsingPrompt.contains("1500"))
    #expect(AIServicePrompts.jobParsingPrompt.contains("descriptionStart"))
}

@Test func iPhoneScoresOnlyNewOpenJobsThatWereNeverScored() {
    let now = Date()
    func job(description: String? = "Build payment systems.", status: ApplicationStatus = .saved, daysOld: Double = 0) -> JobApplication {
        JobApplication(
            companyName: "Acme", role: "Engineer", location: "Remote", jobDescription: description, status: status,
            createdAt: now.addingTimeInterval(-daysOld * 86_400)
        )
    }
    func isDue(_ job: JobApplication) -> Bool { JobMatchScoringService.isDueForFirstScore(job, referenceDate: now) }

    #expect(isDue(job()))
    #expect(isDue(job(status: .applied, daysOld: 6)))
    #expect(!isDue(job(description: nil)))
    #expect(!isDue(job(description: "  \n")))
    #expect(!isDue(job(daysOld: 8)))
    #expect(!isDue(job(status: .archived)))
    #expect(!isDue(job(status: .rejected)))

    let scored = job()
    scored.matchAssessment = JobMatchAssessment(overallScore: 70, status: .ready, jobDescriptionHash: "an older description")
    #expect(!isDue(scored))
    let failed = job()
    failed.matchAssessment = JobMatchAssessment(status: .failed)
    #expect(!isDue(failed))
    // Another device noted the job had no description yet; nothing was paid for.
    let waiting = job()
    waiting.matchAssessment = JobMatchAssessment(status: .blocked, blockedReason: .missingJobDescription)
    #expect(isDue(waiting))
}

@Test func onlyRequestsThatNeverFinishedAreTransient() {
    #expect(AIServiceError.networkError(URLError(.cancelled)).isTransient)
    #expect(AIServiceError.networkError(URLError(.notConnectedToInternet)).isTransient)
    #expect(AIServiceError.rateLimited.isTransient)
    #expect(!AIServiceError.unauthorized.isTransient)
    #expect(!AIServiceError.parsingError("bad").isTransient)
}

@Test func cleaningUpRefusesATextItWouldHaveToCut() async {
    await #expect(throws: AIServiceError.self) {
        _ = try await JobDescriptionDenoiseService.denoiseDescription(
            provider: .custom, apiKey: "unused", model: "unused",
            description: String(repeating: "a", count: JobDescriptionDenoiseService.maxDescriptionLength + 1)
        )
    }
}
