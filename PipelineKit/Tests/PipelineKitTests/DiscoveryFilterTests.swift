import Foundation
import Testing
@testable import PipelineKit

private let referenceNow = Date(timeIntervalSince1970: 1_790_000_000)

private func posting(
    title: String = "iOS Engineer",
    location: String? = "Remote",
    description: String = "Build great apps.",
    postedDaysAgo: Double? = 1
) -> DiscoveredPostingPayload {
    DiscoveredPostingPayload(
        provider: .lever,
        boardKey: "lever:acme",
        postingID: UUID().uuidString,
        url: "https://jobs.lever.co/acme/1",
        title: title,
        locationText: location,
        descriptionText: description,
        postedAt: postedDaysAgo.map { referenceNow.addingTimeInterval(-$0 * 86_400) }
    )
}

private let indiaProfile = DiscoverySearchProfile(workAuthorizationCountries: ["India"])
private let bengaluruPreferences = JobMatchPreferences(preferredLocations: ["Bengaluru"])

private func eligibility(
    _ posting: DiscoveredPostingPayload,
    profile: DiscoverySearchProfile = indiaProfile,
    preferences: JobMatchPreferences = bengaluruPreferences
) -> DiscoveryEligibility {
    DiscoveryFilter.evaluate(posting, profile: profile, preferences: preferences, now: referenceNow).eligibility
}

// MARK: - Title

@Test func discoveryFilterMatchesTargetTitlesIgnoringSeniorityAndOrder() {
    let profile = DiscoverySearchProfile(targetTitles: ["Senior iOS Engineer", "Mobile Developer"])

    #expect(DiscoveryFilter.passesTitle("iOS Engineer II", profile: profile))
    #expect(DiscoveryFilter.passesTitle("Staff Engineer, iOS", profile: profile))
    #expect(DiscoveryFilter.passesTitle("Senior Mobile Developer (React Native)", profile: profile))
    #expect(!DiscoveryFilter.passesTitle("Android Engineer", profile: profile))
    #expect(!DiscoveryFilter.passesTitle("iOS Designer", profile: profile))
}

@Test func discoveryFilterRejectsExcludedTitleTerms() {
    let profile = DiscoverySearchProfile(targetTitles: ["iOS Engineer"], excludedTitleTerms: ["Staff", "contract"])

    #expect(DiscoveryFilter.passesTitle("Senior iOS Engineer", profile: profile))
    #expect(!DiscoveryFilter.passesTitle("Staff iOS Engineer", profile: profile))
    #expect(!DiscoveryFilter.passesTitle("iOS Engineer (Contract)", profile: profile))
}

@Test func discoveryFilterEmptyProfilePassesEveryTitle() {
    let evaluation = DiscoveryFilter.evaluate(
        posting(title: "Account Executive"),
        profile: DiscoverySearchProfile(),
        preferences: JobMatchPreferences(),
        now: referenceNow
    )

    #expect(evaluation.passesTitle)
    #expect(evaluation.eligibility == .pass)
    #expect(!evaluation.isTooOld)
    #expect(evaluation.entersInbox)
}

// MARK: - Eligibility

@Test func discoveryEligibilityFailsCountryRestrictedRemoteOutsideAuthorization() {
    let evaluation = DiscoveryFilter.evaluate(
        posting(location: "Remote (US only)"),
        profile: indiaProfile,
        preferences: bengaluruPreferences,
        now: referenceNow
    )

    #expect(evaluation.eligibility == .fail)
    #expect(!evaluation.entersInbox)
    #expect(eligibility(posting(location: "Remote", description: "Candidates must be based in the United States.")) == .fail)
    #expect(eligibility(posting(location: "Remote", description: "Applicants must be authorized to work in the U.S.")) == .fail)
}

@Test func discoveryEligibilityPassesUnrestrictedOrAuthorizedRemote() {
    #expect(eligibility(posting(location: "Remote")) == .pass)
    #expect(eligibility(posting(location: "Remote - India")) == .pass)
    #expect(eligibility(posting(location: "Remote", description: "You must be authorized to work in India.")) == .pass)
    #expect(eligibility(posting(location: "Remote", description: "Full time only.")) == .pass)
    #expect(eligibility(posting(location: "Remote (US only)"), profile: DiscoverySearchProfile(workAuthorizationCountries: ["IN", "USA"])) == .pass)
}

@Test func discoveryEligibilityKeepsUnresolvedRestrictionsUnknown() {
    #expect(eligibility(posting(location: "Remote (EMEA)")) == .unknown)
    #expect(eligibility(posting(location: "Remote", description: "You must be based in EMEA.")) == .unknown)
    #expect(eligibility(posting(location: "Remote", description: "Must be eligible to work in the country you apply from.")) == .unknown)
    #expect(eligibility(posting(location: "Remote (US only)"), profile: DiscoverySearchProfile()) == .unknown)
}

@Test func discoveryEligibilityChecksOnSiteLocationsAndWorkModes() {
    #expect(eligibility(posting(location: "Bengaluru")) == .pass)
    #expect(eligibility(posting(location: "Hybrid - Bengaluru, India")) == .pass)
    #expect(eligibility(posting(location: "London, United Kingdom")) == .fail)
    #expect(eligibility(posting(location: "Dublin")) == .unknown)
    #expect(eligibility(posting(location: nil)) == .unknown)

    let remoteOnly = JobMatchPreferences(allowedWorkModes: [.remote], preferredLocations: ["Bengaluru"])
    #expect(eligibility(posting(location: "On-site, Bengaluru"), preferences: remoteOnly) == .fail)
}

@Test func discoveryEligibilityNeverPassesSponsorshipTextWhenSponsorshipIsRequired() {
    let needsSponsorship = DiscoverySearchProfile(workAuthorizationCountries: ["India"], requiresSponsorship: true)
    let sponsorshipPosting = posting(location: "Remote", description: "Visa sponsorship available for the right candidate.")

    #expect(eligibility(sponsorshipPosting, profile: needsSponsorship) == .unknown)
    #expect(eligibility(posting(location: "Remote", description: "We cannot sponsor visas."), profile: needsSponsorship) == .unknown)
    #expect(eligibility(posting(location: "Remote (US only)", description: "H-1B sponsorship offered."), profile: needsSponsorship) == .unknown)
    #expect(eligibility(posting(location: "Remote"), profile: needsSponsorship) == .pass)
    #expect(eligibility(sponsorshipPosting, profile: indiaProfile) == .pass)
}

// MARK: - Age

@Test func discoveryFilterAppliesPostingAgeLimit() {
    let profile = DiscoverySearchProfile(maxPostingAgeDays: 14)
    let evaluate = { (posting: DiscoveredPostingPayload, profile: DiscoverySearchProfile) in
        DiscoveryFilter.evaluate(posting, profile: profile, preferences: JobMatchPreferences(), now: referenceNow)
    }

    let old = evaluate(posting(postedDaysAgo: 20), profile)
    #expect(old.isTooOld)
    #expect(!old.entersInbox)
    #expect(!evaluate(posting(postedDaysAgo: 5), profile).isTooOld)
    #expect(!evaluate(posting(postedDaysAgo: nil), profile).isTooOld)
    #expect(!evaluate(posting(postedDaysAgo: 400), DiscoverySearchProfile()).isTooOld)
}

// MARK: - Score

@Test func discoveryLocalScoreOrdersPostingsByFit() {
    let profile = DiscoverySearchProfile(
        targetTitles: ["iOS Engineer"],
        seniority: .senior,
        mustHaveSkills: ["Swift", "SwiftUI"],
        niceToHaveSkills: ["Combine"]
    )
    let strong = posting(title: "Senior iOS Engineer", description: "Swift, SwiftUI and Combine.", postedDaysAgo: 1)
    let partial = posting(title: "iOS Engineer", description: "Mostly Swift.", postedDaysAgo: 10)
    let weak = posting(title: "Backend Engineer", description: "Go and Postgres.", postedDaysAgo: 2)

    let scores = [strong, partial, weak].map { DiscoveryLocalScorer.score($0, profile: profile, now: referenceNow) }

    #expect(scores[0] > scores[1])
    #expect(scores[1] > scores[2])
    #expect(scores.allSatisfy { (0...100).contains($0) })
    #expect(DiscoveryLocalScorer.score(strong, profile: profile, now: referenceNow) == scores[0])
}

@Test func discoveryLocalScoreMatchesSymbolSkillsAsWritten() {
    let profile = DiscoverySearchProfile(mustHaveSkills: ["C++"])
    let matching = posting(description: "Modern C++ experience.", postedDaysAgo: nil)
    let missing = posting(description: "C and Rust experience.", postedDaysAgo: nil)

    #expect(DiscoveryLocalScorer.score(matching, profile: profile, now: referenceNow)
        > DiscoveryLocalScorer.score(missing, profile: profile, now: referenceNow))
}

// MARK: - Profile storage

@Test func discoverySearchProfileRoundTripsThroughStorageJSON() throws {
    let profile = DiscoverySearchProfile(
        targetTitles: ["iOS Engineer", "Mobile Developer"],
        excludedTitleTerms: ["Staff"],
        seniority: .senior,
        mustHaveSkills: ["Swift"],
        niceToHaveSkills: ["Combine"],
        workAuthorizationCountries: ["India"],
        requiresSponsorship: false,
        maxPostingAgeDays: 21,
        generatedFromResumeRevisionID: UUID(),
        updatedAt: Date(timeIntervalSince1970: 1_780_000_000)
    )

    let data = try #require(profile.storageData())
    #expect(DiscoverySearchProfile(storageData: data) == profile)
    #expect(DiscoverySearchProfile(storageData: nil) == nil)
}

@Test func discoverySearchProfileDecodesPartialJSONWithDefaults() throws {
    let data = Data(#"{"targetTitles": ["iOS Engineer"], "seniority": "unknown-band", "futureField": 1}"#.utf8)
    let profile = try #require(DiscoverySearchProfile(storageData: data))

    #expect(profile.targetTitles == ["iOS Engineer"])
    #expect(profile.seniority == nil)
    #expect(profile.workAuthorizationCountries.isEmpty)
    #expect(profile.requiresSponsorship == nil)
    #expect(profile.maxPostingAgeDays == nil)
}

@Test func discoverySearchProfileParsesListInput() {
    #expect(DiscoverySearchProfile.parseList(" Swift, swift ;SwiftUI\n\nCombine, ") == ["Swift", "SwiftUI", "Combine"])
}
