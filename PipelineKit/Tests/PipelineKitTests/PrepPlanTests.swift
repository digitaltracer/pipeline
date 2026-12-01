import Foundation
import SwiftData
import Testing
@testable import PipelineKit

private let sampleResumeJSON = """
{
  "name": "Sam Doe",
  "experience": [
    {
      "title": "Backend Engineer",
      "company": "Acme",
      "responsibilities": [
        "Built payment APIs in Go serving 2M requests a day",
        "Ran PostgreSQL migrations with zero downtime"
      ]
    }
  ],
  "skills": { "Languages": ["Go", "Python", "C++"], "Data": ["PostgreSQL", "Redis"] }
}
"""

private func makePrepContext() throws -> ModelContext {
    let schema = Schema([PrepPlan.self, PrepRequirement.self, PrepStep.self])
    let container = try ModelContainer(
        for: schema,
        configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
    )
    return ModelContext(container)
}

private func requirementDraft(
    _ text: String,
    importance: PrepRequirementImportance = .required,
    status: PrepMatchStatus = .missing
) -> SkillGapRequirementDraft {
    SkillGapRequirementDraft(
        text: text,
        category: .technical,
        importance: importance,
        jobQuote: text,
        status: status,
        resumeEvidence: "",
        evidenceVerified: true,
        note: "Not on the resume."
    )
}

// MARK: - Gap analysis parsing

@Test func gapAnalysisParsesFencedJSONAndKeepsVerifiedEvidence() throws {
    let response = """
    ```json
    {
      "roleSummary": "Backend role focused on payments.",
      "requirements": [
        {"text": "Go services", "category": "technical", "importance": "required", "jobQuote": "5+ years of Go",
         "status": "covered", "resumeEvidence": "Built payment APIs in Go serving 2M requests a day", "note": ""},
        {"text": "Kubernetes", "category": "tooling", "importance": "preferred", "jobQuote": "Kubernetes a plus",
         "status": "missing", "resumeEvidence": "", "note": "No container orchestration shown."}
      ]
    }
    ```
    """

    let draft = try SkillGapAnalysisService.parse(response, resumeJSON: sampleResumeJSON)

    #expect(draft.roleSummary == "Backend role focused on payments.")
    #expect(draft.requirements.count == 2)
    #expect(draft.requirements[0].status == .covered)
    #expect(draft.requirements[0].evidenceVerified)
    #expect(draft.requirements[1].importance == .preferred)
    #expect(draft.requirements[1].status == .missing)
}

@Test func gapAnalysisDowngradesCoverageWhenEvidenceIsNotInTheResume() throws {
    let response = """
    {"roleSummary": "", "requirements": [
      {"text": "Kubernetes", "category": "tooling", "importance": "required", "jobQuote": "Kubernetes",
       "status": "covered", "resumeEvidence": "Operated Kubernetes clusters in production", "note": ""}
    ]}
    """

    let draft = try SkillGapAnalysisService.parse(response, resumeJSON: sampleResumeJSON)

    #expect(draft.requirements[0].status == .partial)
    #expect(!draft.requirements[0].evidenceVerified)
}

@Test func gapAnalysisAcceptsProseAroundJSONAndSnakeCaseKeys() throws {
    let response = """
    Here is the analysis:
    {"role_summary": "Data role.", "requirements": [
      {"requirement": "PostgreSQL", "importance": "nice to have", "job_quote": "Postgres", "status": "partial",
       "resume_evidence": "postgresql migrations", "note": "Depth unclear."},
      {"requirement": "postgresql", "status": "missing"}
    ]}
    Hope that helps.
    """

    let draft = try SkillGapAnalysisService.parse(response, resumeJSON: sampleResumeJSON)

    #expect(draft.roleSummary == "Data role.")
    #expect(draft.requirements.count == 1)
    #expect(draft.requirements[0].importance == .preferred)
    #expect(draft.requirements[0].evidenceVerified)
}

@Test func gapAnalysisRejectsRepliesWithoutRequirements() {
    #expect(throws: AIServiceError.self) {
        try SkillGapAnalysisService.parse("not json", resumeJSON: sampleResumeJSON)
    }
    #expect(throws: AIServiceError.self) {
        try SkillGapAnalysisService.parse(#"{"requirements": []}"#, resumeJSON: sampleResumeJSON)
    }
}

@Test func gapAnalysisPromptCarriesEarlierRequirementNamesOnARecheck() {
    let prompt = SkillGapAnalysisService.userPrompt(
        role: "Backend Engineer",
        company: "Acme",
        jobDescription: "Go and Kubernetes",
        resumeJSON: sampleResumeJSON,
        knownRequirements: ["Production Kubernetes experience"]
    )
    #expect(prompt.contains("- Production Kubernetes experience"))
}

// MARK: - Evidence

@Test func evidenceMatcherFindsPhrasesAcrossPunctuationAndCase() {
    let text = ResumeEvidenceMatcher.searchableText(fromResumeJSON: sampleResumeJSON)

    #expect(ResumeEvidenceMatcher.contains("built payment APIs in Go", in: text))
    #expect(ResumeEvidenceMatcher.contains("PostgreSQL migrations, zero downtime", in: text))
    #expect(ResumeEvidenceMatcher.contains("C++", in: text))
    #expect(!ResumeEvidenceMatcher.contains("Kubernetes", in: text))
    #expect(!ResumeEvidenceMatcher.contains("Built payment APIs in Rust", in: text))
    #expect(!ResumeEvidenceMatcher.contains("", in: text))
}

// MARK: - Plan parsing

private func gapInput(_ id: Int, _ text: String, requirementID: UUID = UUID()) -> PrepGapInput {
    PrepGapInput(
        id: id,
        requirementID: requirementID,
        text: text,
        category: .technical,
        importance: .required,
        matchStatus: .missing,
        userLevel: .newToMe,
        note: ""
    )
}

@Test func planParsingStripsLinksClampsHoursAndIgnoresUnknownGaps() throws {
    let response = """
    {"summary": "Focus on Kubernetes. See https://example.com/guide for more.",
     "gaps": [
       {"id": 1, "strategy": "learn", "targetLevel": "can do with docs",
        "steps": [
          {"title": "Read the workloads section (https://kubernetes.io/docs)", "detail": "Pods and deployments.", "kind": "study", "hours": 3},
          {"title": "Deploy a service", "detail": "On a local cluster.", "kind": "exercise", "hours": 400},
          {"title": "", "detail": "no title", "kind": "study", "hours": 1}
        ],
        "proofProject": "Ship a small API on a local cluster.",
        "likelyQuestions": ["What is a pod?", ""],
        "honestAnswer": "I have not run it in production yet."},
       {"id": 9, "strategy": "learn", "steps": []},
       {"requirement": "Terraform", "strategy": "practice", "steps": [{"title": "Write a module", "hours": "2"}]},
       {"id": 1, "strategy": "skip", "steps": []}
     ]}
    """

    let draft = try PrepPlanGenerationService.parse(response, gaps: [gapInput(1, "Kubernetes"), gapInput(2, "Terraform")])

    #expect(!draft.summary.contains("http"))
    #expect(draft.gaps.count == 2)

    let kubernetes = try #require(draft.gaps.first { $0.id == 1 })
    #expect(kubernetes.strategy == .learn)
    #expect(kubernetes.steps.count == 2)
    #expect(kubernetes.steps[0].title == "Read the workloads section")
    #expect(kubernetes.steps[1].hours == 40)
    #expect(kubernetes.likelyQuestions == ["What is a pod?"])

    let terraform = try #require(draft.gaps.first { $0.id == 2 })
    #expect(terraform.strategy == .practise)
    #expect(terraform.steps.first?.hours == 2)
}

@Test func planParsingDropsStepsForSkippedGapsAndRejectsEmptyReplies() throws {
    let skipped = try PrepPlanGenerationService.parse(
        #"{"summary": "", "gaps": [{"id": 1, "strategy": "skip", "steps": [{"title": "x", "hours": 1}]}]}"#,
        gaps: [gapInput(1, "Kubernetes")]
    )
    #expect(skipped.gaps[0].steps.isEmpty)

    #expect(throws: AIServiceError.self) {
        try PrepPlanGenerationService.parse(#"{"summary": "", "gaps": []}"#, gaps: [gapInput(1, "Kubernetes")])
    }
}

@Test func planPromptStatesTheTimeBudgetAndEachGap() {
    let prompt = PrepPlanGenerationService.userPrompt(
        role: "Backend Engineer",
        company: "Acme",
        gaps: [gapInput(1, "Kubernetes")],
        weeks: 4,
        hoursPerWeek: 6,
        growthAreas: ["System design depth"]
    )
    #expect(prompt.contains("4 weeks at 6 hours per week, 24 hours in total"))
    #expect(prompt.contains("id 1: Kubernetes"))
    #expect(prompt.contains("System design depth"))
}

// MARK: - Scheduler

@Test func schedulerPacksMustHavesFirstAndKeepsStepOrder() {
    let preferred = PrepSchedulableRequirement(
        id: UUID(), importance: .preferred, orderIndex: 0,
        steps: [PrepSchedulableStep(id: UUID(), hours: 3)]
    )
    let requiredSteps = [
        PrepSchedulableStep(id: UUID(), hours: 4),
        PrepSchedulableStep(id: UUID(), hours: 3),
        PrepSchedulableStep(id: UUID(), hours: 2)
    ]
    let required = PrepSchedulableRequirement(id: UUID(), importance: .required, orderIndex: 1, steps: requiredSteps)

    let result = PrepPlanScheduler.schedule(requirements: [preferred, required], hoursPerWeek: 6, weeks: 4)

    #expect(result.weekByStepID[requiredSteps[0].id] == 0)
    #expect(result.weekByStepID[requiredSteps[1].id] == 1)
    #expect(result.weekByStepID[requiredSteps[2].id] == 1)
    #expect(result.weekByStepID[preferred.steps[0].id] == 2)
    #expect(result.remainingHours == 12)
    #expect(result.capacityHours == 24)
    #expect(result.fits)
}

@Test func schedulerReportsRequirementsThatDoNotFit() {
    let first = PrepSchedulableRequirement(
        id: UUID(), importance: .required, orderIndex: 0,
        steps: [PrepSchedulableStep(id: UUID(), hours: 6), PrepSchedulableStep(id: UUID(), hours: 6)]
    )
    let second = PrepSchedulableRequirement(
        id: UUID(), importance: .preferred, orderIndex: 1,
        steps: [PrepSchedulableStep(id: UUID(), hours: 2)]
    )

    let result = PrepPlanScheduler.schedule(requirements: [first, second], hoursPerWeek: 6, weeks: 2)

    #expect(result.weekByStepID[second.steps[0].id] == 2)
    #expect(result.overflowRequirementIDs == [second.id])
    #expect(!result.fits)
}

@Test func schedulerRunsLongStepsAcrossWeeksAndSkipsCompletedOnes() {
    let done = PrepSchedulableStep(id: UUID(), hours: 5, isCompleted: true)
    let long = PrepSchedulableStep(id: UUID(), hours: 8)
    let next = PrepSchedulableStep(id: UUID(), hours: 3)
    let requirement = PrepSchedulableRequirement(id: UUID(), importance: .required, orderIndex: 0, steps: [done, long, next])

    let result = PrepPlanScheduler.schedule(requirements: [requirement], hoursPerWeek: 6, weeks: 4, startWeek: 1)

    #expect(result.weekByStepID[done.id] == nil)
    #expect(result.weekByStepID[long.id] == 1)
    #expect(result.weekByStepID[next.id] == 2)
    #expect(result.remainingHours == 11)
    #expect(result.capacityHours == 18)
}

@Test func readinessWeighsMustHavesDouble() {
    let required = PrepSchedulableRequirement(
        id: UUID(), importance: .required, orderIndex: 0,
        steps: [PrepSchedulableStep(id: UUID(), hours: 2, isCompleted: true), PrepSchedulableStep(id: UUID(), hours: 2)]
    )
    let preferred = PrepSchedulableRequirement(
        id: UUID(), importance: .preferred, orderIndex: 1,
        steps: [PrepSchedulableStep(id: UUID(), hours: 4)]
    )

    #expect(PrepPlanScheduler.readiness(requirements: [required, preferred]) == 33)
    #expect(PrepPlanScheduler.readiness(requirements: []) == nil)
}

@Test func schedulerCountsWeeksToTheTargetDate() {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(PrepPlanScheduler.weeks(from: start, to: nil) == 4)
    #expect(PrepPlanScheduler.weeks(from: start, to: start.addingTimeInterval(10 * 86_400)) == 2)
    #expect(PrepPlanScheduler.weeks(from: start, to: start.addingTimeInterval(-86_400)) == 1)
    #expect(PrepPlanScheduler.currentWeek(from: start, now: start.addingTimeInterval(15 * 86_400)) == 2)
}

// MARK: - Saving and merging

@Test func prepPlanIsCreatedFromAGapAnalysis() throws {
    let context = try makePrepContext()
    let analysis = SkillGapAnalysisDraft(
        roleSummary: "Backend role.",
        requirements: [
            requirementDraft("Go services", status: .covered),
            requirementDraft("Kubernetes"),
            requirementDraft("Terraform", importance: .preferred, status: .partial)
        ]
    )

    let plan = try PrepPlanService.createPlan(
        from: analysis,
        companyName: " Acme ",
        role: "Backend Engineer",
        jobURL: "https://example.com/job",
        jobDescription: "Go, Kubernetes, Terraform",
        resumeRevisionID: UUID(),
        targetDate: nil,
        hoursPerWeek: 0,
        in: context
    )

    #expect(plan.displayTitle == "Backend Engineer at Acme")
    #expect(plan.status == .gapsReady)
    #expect(plan.hoursPerWeek == 1)
    #expect(plan.sortedRequirements.map(\.text) == ["Go services", "Kubernetes", "Terraform"])
    #expect(plan.gaps.map(\.text) == ["Kubernetes", "Terraform"])
    #expect(plan.jobDescriptionHash != nil)
}

@Test func applyingAPlanSettlesKnownAndSkippedGapsWithoutSteps() throws {
    let context = try makePrepContext()
    let analysis = SkillGapAnalysisDraft(
        roleSummary: "",
        requirements: [
            requirementDraft("Kubernetes"),
            requirementDraft("Terraform"),
            requirementDraft("GraphQL", importance: .preferred),
            requirementDraft("Rust", importance: .preferred)
        ]
    )
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let plan = try PrepPlanService.createPlan(
        from: analysis, companyName: "Acme", role: "Backend Engineer", jobURL: nil,
        jobDescription: "jd", resumeRevisionID: nil,
        targetDate: start.addingTimeInterval(28 * 86_400), hoursPerWeek: 6, in: context, now: start
    )
    let requirements = plan.sortedRequirements
    requirements[0].userLevel = .newToMe
    requirements[1].userLevel = .knowIt
    requirements[2].userLevel = .skip
    requirements[3].userLevel = .someExposure

    let inputs = PrepPlanService.planInputs(for: plan)
    #expect(inputs.map(\.text) == ["Kubernetes", "Rust"])

    let draft = PrepPlanDraft(
        summary: "Focus on Kubernetes.",
        gaps: [
            PrepGapPlanDraft(
                id: 1, strategy: .learn, targetLevel: "can do with docs",
                steps: [
                    PrepStepDraft(title: "Concepts", detail: "", kind: .study, hours: 4),
                    PrepStepDraft(title: "Deploy", detail: "", kind: .exercise, hours: 4)
                ],
                proofProject: "Ship an API", likelyQuestions: ["What is a pod?"], honestAnswer: "Not yet in production."
            )
        ]
    )

    let result = try PrepPlanService.applyPlan(draft, inputs: inputs, to: plan, in: context, now: start)

    #expect(plan.status == .planReady)
    #expect(plan.planSummary == "Focus on Kubernetes.")
    #expect(requirements[0].strategy == .learn)
    #expect(requirements[0].sortedSteps.map(\.weekIndex) == [0, 1])
    #expect(requirements[1].strategy == .resumeFix)
    #expect(requirements[1].sortedSteps.isEmpty)
    #expect(requirements[2].strategy == .skip)
    // The model left Rust out, so it falls back to a strategy from the user's level.
    #expect(requirements[3].strategy == .practise)
    #expect(result.fits)
    #expect(PrepPlanService.readiness(for: plan) == 0)

    requirements[0].sortedSteps[0].setCompleted(true)
    #expect(PrepPlanService.readiness(for: plan) == 50)
}

@Test func regeneratingAPlanKeepsCompletedSteps() throws {
    let context = try makePrepContext()
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let plan = try PrepPlanService.createPlan(
        from: SkillGapAnalysisDraft(roleSummary: "", requirements: [requirementDraft("Kubernetes")]),
        companyName: "Acme", role: "Backend Engineer", jobURL: nil, jobDescription: "jd",
        resumeRevisionID: nil, targetDate: nil, hoursPerWeek: 6, in: context, now: start
    )
    let requirement = plan.sortedRequirements[0]
    requirement.userLevel = .newToMe

    func draft(_ titles: [String]) -> PrepPlanDraft {
        PrepPlanDraft(summary: "", gaps: [
            PrepGapPlanDraft(
                id: 1, strategy: .learn, targetLevel: "",
                steps: titles.map { PrepStepDraft(title: $0, detail: "", kind: .study, hours: 2) },
                proofProject: "", likelyQuestions: [], honestAnswer: ""
            )
        ])
    }

    try PrepPlanService.applyPlan(draft(["Concepts", "Deploy"]), inputs: PrepPlanService.planInputs(for: plan), to: plan, in: context, now: start)
    requirement.sortedSteps[0].setCompleted(true)

    try PrepPlanService.applyPlan(draft(["Networking", "Helm"]), inputs: PrepPlanService.planInputs(for: plan), to: plan, in: context, now: start)

    #expect(requirement.sortedSteps.map(\.title) == ["Concepts", "Networking", "Helm"])
    #expect(requirement.sortedSteps.map(\.isCompleted) == [true, false, false])
}

@Test func recheckKeepsUserLevelsAddsNewGapsAndDropsVanishedOnes() throws {
    let context = try makePrepContext()
    let firstRevision = UUID()
    let plan = try PrepPlanService.createPlan(
        from: SkillGapAnalysisDraft(roleSummary: "", requirements: [
            requirementDraft("Production Kubernetes experience"),
            requirementDraft("Terraform"),
            requirementDraft("GraphQL")
        ]),
        companyName: "Acme", role: "Backend Engineer", jobURL: nil, jobDescription: "jd",
        resumeRevisionID: firstRevision, targetDate: nil, hoursPerWeek: 6, in: context
    )
    let kubernetes = plan.sortedRequirements[0]
    kubernetes.userLevel = .someExposure
    let graphQL = plan.sortedRequirements[2]
    let finished = PrepStep(title: "Build a schema", hours: 2)
    context.insert(finished)
    finished.requirement = graphQL
    finished.setCompleted(true)
    try context.save()

    #expect(PrepPlanService.isStale(plan, currentResumeRevisionID: UUID()))

    let secondRevision = UUID()
    try PrepPlanService.applyRecheck(
        SkillGapAnalysisDraft(roleSummary: "Updated.", requirements: [
            requirementDraft("production kubernetes experience", status: .partial),
            requirementDraft("Observability")
        ]),
        to: plan,
        resumeRevisionID: secondRevision,
        in: context
    )

    let texts = plan.sortedRequirements.map(\.text)
    #expect(texts == ["Production Kubernetes experience", "Observability", "GraphQL"])
    #expect(kubernetes.userLevel == .someExposure)
    #expect(kubernetes.matchStatus == .partial)
    #expect(plan.sortedRequirements[1].userLevel == .unreviewed)
    #expect(plan.roleSummary == "Updated.")
    #expect(!PrepPlanService.isStale(plan, currentResumeRevisionID: secondRevision))
}

@Test func prepPlanGoesStaleWhenTheLinkedDescriptionChanges() throws {
    let context = try makePrepContext()
    let application = JobApplication(
        companyName: "Acme",
        role: "Backend Engineer",
        location: "Remote",
        jobDescription: "Go and Kubernetes"
    )
    context.insert(application)
    let revision = UUID()
    let plan = try PrepPlanService.createPlan(
        from: SkillGapAnalysisDraft(roleSummary: "", requirements: [requirementDraft("Kubernetes")]),
        companyName: "Acme", role: "Backend Engineer", jobURL: nil, jobDescription: "Go and Kubernetes",
        resumeRevisionID: revision, targetDate: nil, hoursPerWeek: 6, application: application, in: context
    )

    #expect(!PrepPlanService.isStale(plan, currentResumeRevisionID: revision))
    #expect(application.prepPlans?.count == 1)

    application.jobDescription = "Go, Kubernetes and Rust"
    #expect(PrepPlanService.isStale(plan, currentResumeRevisionID: revision))
}
