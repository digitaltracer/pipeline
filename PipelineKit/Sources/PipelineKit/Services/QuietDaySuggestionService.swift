import Foundation

/// Something worth doing on a day when nothing is due.
public struct QuietDaySuggestion: Identifiable {
    public enum Kind: Equatable, Sendable {
        /// The best scored saved job.
        case bestMatch(score: Int)
        /// The oldest saved job, when none has a current score.
        case longestSaved
        /// Applied, with nothing heard or planned since.
        case goneQuiet(since: Date)
        /// A saved job whose posting closes soon.
        case closingSoon(on: Date)
    }

    public let kind: Kind
    public let application: JobApplication
    public let matchScore: Int?

    public var id: UUID { application.id }
}

/// Picks at most one saved match, one unanswered application and one closing posting, each a different job.
public struct QuietDaySuggestionService {
    public static let quietDays = 14
    public static let closingDays = 14
    public static let snoozeDays = 7

    private let calendar: Calendar

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    /// `snoozedUntil` maps an application's id to when "Not now" wears off.
    public func suggestions(
        from applications: [JobApplication],
        snoozedUntil: [String: Date],
        currentResumeRevisionID: UUID?,
        matchPreferences: JobMatchPreferences,
        now: Date = Date()
    ) -> [QuietDaySuggestion] {
        let today = calendar.startOfDay(for: now)
        let open = applications.filter { (snoozedUntil[$0.id.uuidString] ?? .distantPast) <= now }

        func score(_ application: JobApplication) -> Int? {
            guard let assessment = application.matchAssessment, assessment.status == .ready,
                  !JobMatchScoringService.isStale(
                    assessment, application: application,
                    currentResumeRevisionID: currentResumeRevisionID, preferences: matchPreferences
                  )
            else { return nil }
            return assessment.overallScore
        }

        let saved = open.filter { application in
            guard application.status == .saved, !application.isInApplyQueue else { return false }
            return application.applicationDeadline.map { $0 >= today } ?? true
        }

        let closingLimit = calendar.date(byAdding: .day, value: Self.closingDays + 1, to: today) ?? today
        let closing = saved
            .compactMap { application in application.applicationDeadline.map { (application, $0) } }
            .filter { $0.1 < closingLimit }
            .min { $0.1 < $1.1 }

        var picks: [QuietDaySuggestion] = []
        let others = saved.filter { $0.id != closing?.0.id }
        let scored = others.compactMap { application in score(application).map { (application, $0) } }
        if let best = scored.max(by: { ($0.1, $1.0.createdAt) < ($1.1, $0.0.createdAt) }) {
            picks.append(QuietDaySuggestion(kind: .bestMatch(score: best.1), application: best.0, matchScore: best.1))
        } else if let oldest = others.min(by: { $0.createdAt < $1.createdAt }) {
            picks.append(QuietDaySuggestion(kind: .longestSaved, application: oldest, matchScore: nil))
        }

        let quietLimit = calendar.date(byAdding: .day, value: -Self.quietDays, to: now) ?? now
        let quiet = open
            .filter { $0.status == .applied && $0.activeFollowUpSteps.isEmpty && $0.nextFollowUpDate == nil }
            .compactMap { application in lastContact(with: application).map { (application, $0) } }
            .filter { $0.1 <= quietLimit }
            // The most recent silence is the one a follow-up can still change.
            .max { $0.1 < $1.1 }
        if let quiet {
            picks.append(QuietDaySuggestion(kind: .goneQuiet(since: quiet.1), application: quiet.0, matchScore: nil))
        }

        if let closing {
            picks.append(QuietDaySuggestion(kind: .closingSoon(on: closing.1), application: closing.0, matchScore: score(closing.0)))
        }
        return picks
    }

    /// Applying, a finished follow-up or a logged message, whichever came last. Notes don't count as contact.
    private func lastContact(with application: JobApplication) -> Date? {
        let messages = application.sortedActivities
            .filter { [.interview, .email, .call, .text, .followUp].contains($0.kind) }
            .map(\.occurredAt)
        let followUps = application.sortedFollowUpSteps.compactMap(\.completedAt)
        return ([application.submittedAt].compactMap { $0 } + messages + followUps).max()
    }
}
