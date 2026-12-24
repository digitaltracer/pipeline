import Foundation
import Testing
@testable import PipelineKit

private let now = Date(timeIntervalSince1970: 1_798_100_000)
private func days(_ count: Int) -> Date { now.addingTimeInterval(Double(count) * 86_400) }

private func saved(_ company: String, score: Int? = nil, deadline: Date? = nil, savedOn: Date = days(-5)) -> JobApplication {
    let application = JobApplication(companyName: company, role: "Engineer", location: "Remote", jobDescription: "Build \(company).")
    application.createdAt = savedOn
    application.applicationDeadline = deadline
    if let score {
        application.matchAssessment = JobMatchAssessment(
            overallScore: score, status: .ready, resumeRevisionID: nil,
            jobDescriptionHash: JobMatchScoringService.jobDescriptionHash(for: application),
            preferencesFingerprint: JobMatchPreferences().fingerprint,
            scoringVersion: JobMatchScoringService.scoringVersion, scoredAt: now
        )
    }
    return application
}

private func applied(_ company: String, daysAgo: Int) -> JobApplication {
    JobApplication(companyName: company, role: "Engineer", location: "Remote", status: .applied, appliedDate: days(-daysAgo))
}

private func picks(_ applications: [JobApplication], snoozedUntil: [String: Date] = [:]) -> [QuietDaySuggestion] {
    QuietDaySuggestionService().suggestions(
        from: applications, snoozedUntil: snoozedUntil, currentResumeRevisionID: nil,
        matchPreferences: JobMatchPreferences(), now: now
    )
}

@Test func quietDayPicksOneOfEachKindInOrder() {
    let result = picks([
        saved("Closing", score: 95, deadline: days(5)), saved("Weak", score: 60), saved("Strong", score: 88), applied("Silent", daysAgo: 16)
    ])
    #expect(result.map(\.application.companyName) == ["Strong", "Silent", "Closing"])
    #expect(result.map(\.matchScore) == [88, nil, 95])
    #expect(result.first?.kind == .bestMatch(score: 88))
}

@Test func quietDayFallsBackToTheOldestSavedJobWithoutScores() {
    let result = picks([saved("Newer", savedOn: days(-2)), saved("Older", savedOn: days(-9))])
    #expect(result.map(\.application.companyName) == ["Older"])
    #expect(result.first?.kind == .longestSaved)
}

@Test func quietDaySkipsQueuedExpiredAndFarDeadlines() {
    let queued = saved("Queued", score: 90)
    queued.setApplyQueue(true)
    #expect(picks([queued, saved("Expired", score: 90, deadline: days(-2))]).isEmpty)
    #expect(picks([saved("Far", deadline: days(40))]).first?.kind == .longestSaved)
}

@Test func quietDayLeavesOutApplicationsWithRecentContactOrAPlan() {
    let planned = applied("Planned", daysAgo: 30)
    planned.nextFollowUpDate = days(3)
    let wrote = applied("Wrote", daysAgo: 30)
    wrote.addActivity(ApplicationActivity(kind: .email, occurredAt: days(-3), application: wrote))
    #expect(picks([planned, wrote, applied("Recent", daysAgo: 10)]).isEmpty)
}

@Test func quietDaySnoozeHidesAJobUntilItEnds() {
    let first = saved("First", score: 90)
    let second = saved("Second", score: 80)
    let key = first.id.uuidString
    #expect(picks([first, second], snoozedUntil: [key: days(7)]).map(\.application.companyName) == ["Second"])
    #expect(picks([first, second], snoozedUntil: [key: days(-1)]).map(\.application.companyName) == ["First"])
}
