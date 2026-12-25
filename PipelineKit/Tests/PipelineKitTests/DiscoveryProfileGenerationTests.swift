import Foundation
import Testing
@testable import PipelineKit

@Test func discoveryProfileDraftParsesFencedResponseWithSynonyms() throws {
    let response = """
    ```json
    {
      "targetTitles": ["iOS Engineer", "Mobile Engineer", "ios engineer"],
      "titleSynonyms": ["iOS Developer"],
      "excludedTitleTerms": ["Android"],
      "seniority": "Senior",
      "mustHaveSkills": ["Swift", "SwiftUI", " "],
      "niceToHaveSkills": "Combine, GraphQL"
    }
    ```
    """

    let draft = try DiscoveryProfileGenerationService.parseDraft(response)

    #expect(draft.targetTitles == ["iOS Engineer", "Mobile Engineer", "iOS Developer"])
    #expect(draft.excludedTitleTerms == ["Android"])
    #expect(draft.seniority == .senior)
    #expect(draft.mustHaveSkills == ["Swift", "SwiftUI"])
    #expect(draft.niceToHaveSkills == ["Combine", "GraphQL"])
}

@Test func discoveryProfileDraftExtractsJSONFromSurroundingProse() throws {
    let draft = try DiscoveryProfileGenerationService.parseDraft(
        #"Here you go: {"targetTitles": ["Data Engineer"], "seniority": "staff+"} Hope that helps."#
    )

    #expect(draft.targetTitles == ["Data Engineer"])
    #expect(draft.seniority == .staff)
}

@Test func discoveryProfileDraftRejectsEmptyOrInvalidResponses() {
    #expect(throws: AIServiceError.self) {
        try DiscoveryProfileGenerationService.parseDraft("I can't help with that.")
    }
    #expect(throws: AIServiceError.self) {
        try DiscoveryProfileGenerationService.parseDraft(#"{"targetTitles": [], "mustHaveSkills": [], "seniority": "mid"}"#)
    }
    #expect(throws: AIServiceError.self) {
        try DiscoveryProfileGenerationService.parseDraft("")
    }
}

@Test func discoveryProfileDraftMergePreservesEligibilitySettings() {
    let revisionID = UUID()
    let current = DiscoverySearchProfile(
        targetTitles: ["Old Title"],
        excludedTitleTerms: ["Old"],
        seniority: .junior,
        mustHaveSkills: ["Objective-C"],
        niceToHaveSkills: ["UIKit"],
        workAuthorizationCountries: ["India", "United States"],
        requiresSponsorship: true,
        maxPostingAgeDays: 21
    )
    let draft = DiscoveryProfileDraft(
        targetTitles: ["iOS Engineer"],
        excludedTitleTerms: [],
        seniority: .senior,
        mustHaveSkills: ["Swift"],
        niceToHaveSkills: ["Combine"]
    )

    let merged = draft.merged(into: current, resumeRevisionID: revisionID, now: Date(timeIntervalSince1970: 1_790_000_000))

    #expect(merged.targetTitles == ["iOS Engineer"])
    #expect(merged.excludedTitleTerms.isEmpty)
    #expect(merged.seniority == .senior)
    #expect(merged.mustHaveSkills == ["Swift"])
    #expect(merged.niceToHaveSkills == ["Combine"])
    #expect(merged.workAuthorizationCountries == ["India", "United States"])
    #expect(merged.requiresSponsorship == true)
    #expect(merged.maxPostingAgeDays == 21)
    #expect(merged.generatedFromResumeRevisionID == revisionID)
    #expect(merged.updatedAt == Date(timeIntervalSince1970: 1_790_000_000))
}

@Test func discoveryProfileDraftChangesListOnlyDifferingFields() {
    let current = DiscoverySearchProfile(targetTitles: ["iOS Engineer"], seniority: .senior, mustHaveSkills: ["Swift"])
    let draft = DiscoveryProfileDraft(targetTitles: ["iOS Engineer"], seniority: .staff, mustHaveSkills: ["Swift", "SwiftUI"])

    let changes = draft.changes(from: current)

    #expect(changes.map(\.field) == ["Seniority", "Must-have skills"])
    #expect(changes.first?.current == "Senior")
    #expect(changes.first?.drafted == "Staff+")
    #expect(changes.last?.drafted == "Swift, SwiftUI")
}

@Test func discoveryProfileStalenessComparesDraftedRevisionWithCurrentResume() {
    let drafted = UUID()
    let profile = DiscoverySearchProfile(targetTitles: ["iOS Engineer"], generatedFromResumeRevisionID: drafted)

    #expect(!DiscoveryProfileGenerationService.isStale(profile, currentResumeRevisionID: drafted))
    #expect(DiscoveryProfileGenerationService.isStale(profile, currentResumeRevisionID: UUID()))
    #expect(!DiscoveryProfileGenerationService.isStale(profile, currentResumeRevisionID: nil))
    #expect(!DiscoveryProfileGenerationService.isStale(DiscoverySearchProfile(targetTitles: ["Typed"]), currentResumeRevisionID: UUID()))
}

/// Discovery runs never draft the profile, and only the opt-in suggestion service may reach the AI client.
@Test func discoveryRunCodeNeverCallsProfileGenerationOrAI() throws {
    let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let discoveryFolder = repositoryRoot.appendingPathComponent("PipelineKit/Sources/PipelineKit/Services/Discovery")
    let discoveryFiles = try FileManager.default.contentsOfDirectory(at: discoveryFolder, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "swift" }
    let coordinator = repositoryRoot.appendingPathComponent("Pipeline/Services/DiscoveryCoordinator.swift")

    #expect(discoveryFiles.contains { $0.lastPathComponent == "DiscoveryService.swift" })
    for file in discoveryFiles + [coordinator] {
        let source = try String(contentsOf: file, encoding: .utf8)
        #expect(!source.contains("DiscoveryProfileGenerationService"), "\(file.lastPathComponent)")
        if file.lastPathComponent != "CompanySuggestionService.swift" {
            #expect(!source.contains("AICompletionClient"), "\(file.lastPathComponent)")
        }
    }
}
