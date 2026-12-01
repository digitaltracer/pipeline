import Foundation
import SwiftData
import PipelineKit

/// Hooks for the UI tour in `PipelineUITests`. Inert in release builds.
enum UITestSupport {
    static let isolatedStoreArgument = "-uiTestIsolatedStore"

    /// True when the tour asked for a throwaway store, so it never reads or writes real data.
    static var usesIsolatedStore: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains(isolatedStoreArgument)
        #else
        return false
        #endif
    }

    /// Three postings for Discover: a feed, Adzuna and a job alert, with each eligibility.
    static func seedDiscovery(in context: ModelContext) {
        #if DEBUG
        let now = Date()
        let postings: [(DiscoveredPostingPayload, DiscoveryEligibility, Int)] = [
            (DiscoveredPostingPayload(
                provider: nil, origin: .search, sourceName: "Remotive", attributionURL: "https://remotive.com",
                boardKey: "search:remotive", postingID: "tour-1", url: "https://example.com/jobs/payments",
                title: "Senior Backend Engineer, Payments", companyName: "Litware", locationText: "Remote (EU)",
                descriptionText: "Own the ledger services behind card payments. Go, PostgreSQL and Kafka, with on-call shared across the team.",
                postedAt: now.addingTimeInterval(-2 * 3600)
            ), .pass, 91),
            (DiscoveredPostingPayload(
                provider: nil, origin: .search, sourceName: "Adzuna",
                boardKey: AdzunaSearchSource.pseudoBoardKey, postingID: "tour-2", url: "https://example.com/jobs/platform",
                title: "Staff Engineer, Platform", companyName: "Proseware", locationText: "Berlin",
                descriptionText: "Lead the move to a shared deployment platform. Kubernetes and Terraform in production are expected.",
                postedAt: now.addingTimeInterval(-5 * 3600)
            ), .unknown, 84),
            (DiscoveredPostingPayload(
                provider: nil, origin: .alert, sourceName: "LinkedIn alert",
                boardKey: "alert:linkedin", postingID: "tour-3", url: "https://example.com/jobs/sre",
                title: "Site Reliability Engineer", companyName: "VanArsdel", locationText: "Remote (US)",
                descriptionText: "Keep a payments platform up across three regions. US work authorisation required.",
                postedAt: now.addingTimeInterval(-50 * 3600)
            ), .fail, 66)
        ]
        for (payload, eligibility, score) in postings {
            context.insert(DiscoveredJob(payload: payload, eligibility: eligibility, localScore: score))
        }
        try? context.save()
        #endif
    }

    static func seedSampleData(in context: ModelContext) {
        #if DEBUG
        let resumeJSON = """
        {
          "name": "Sam Doe",
          "contact": { "phone": "", "email": "sam@example.com", "linkedin": "", "github": "" },
          "education": [],
          "summary": "Backend engineer with six years in payments.",
          "experience": [
            {
              "title": "Backend Engineer",
              "company": "Acme",
              "location": "Remote",
              "dates": "2020 - Present",
              "responsibilities": [
                "Built payment APIs in Go serving 2M requests a day",
                "Ran PostgreSQL migrations with zero downtime"
              ]
            }
          ],
          "projects": [],
          "skills": { "Languages": ["Go", "Python"], "Data": ["PostgreSQL", "Redis"] }
        }
        """
        let revision = try? ResumeStoreService.saveMasterRevision(rawJSON: resumeJSON, unknownFieldPaths: [], in: context)

        let jobDescription = "We need a senior backend engineer with 5+ years of Go, production Kubernetes experience, Terraform, and strong PostgreSQL. GraphQL and Kafka are a plus. You will design payment systems and lead incident response."
        let application = JobApplication(
            companyName: "Northwind",
            role: "Senior Backend Engineer",
            location: "Remote",
            jobDescription: jobDescription
        )
        context.insert(application)
        // One reply three weeks ago and one application today, so Insights windows differ and pay has data.
        context.insert(JobApplication(
            companyName: "Contoso", role: "Platform Engineer", location: "Remote", status: .interviewing,
            salaryMin: 150_000, salaryMax: 180_000, expectedSalaryMin: 170_000, expectedSalaryMax: 185_000,
            appliedDate: Calendar.current.date(byAdding: .day, value: -20, to: Date())
        ))
        context.insert(JobApplication(
            companyName: "Fabrikam", role: "Backend Engineer", location: "Berlin", status: .applied,
            salaryMin: 140_000, salaryMax: 160_000, appliedDate: Date()
        ))
        // Something due today and an interview this week, so Today has rows to show. The interview stays outside
        // the 48-hour brief window, which can crash in SwiftData (reported separately).
        context.insert(ApplicationTask(title: "Send the take-home questions", dueDate: Date(), application: application))
        context.insert(ApplicationActivity(
            kind: .interview,
            occurredAt: Calendar.current.date(byAdding: .day, value: 4, to: Date()) ?? Date(),
            application: application,
            interviewStage: .technicalRound2,
            scheduledDurationMinutes: 45
        ))

        // Filled Match and Docs tabs, stamped fresh so nothing rescores them.
        application.matchAssessment = JobMatchAssessment(
            overallScore: 78, skillsScore: 82, experienceScore: 85, salaryScore: 60, locationScore: 100,
            matchedSkills: ["Go", "PostgreSQL", "payments"],
            missingSkills: ["Kubernetes in production", "Terraform"],
            summary: "Strong on Go, PostgreSQL and payments. The role runs on Kubernetes and Terraform, and your resume shows neither in production.",
            status: .ready,
            resumeRevisionID: revision?.id,
            jobDescriptionHash: JobMatchScoringService.jobDescriptionHash(for: application),
            preferencesFingerprint: SettingsViewModel().jobMatchPreferences.fingerprint,
            scoringVersion: JobMatchScoringService.scoringVersion,
            scoredAt: Date()
        )
        let resumeSource = try? ResumeStoreService.preferredResumeSource(for: application, in: context)
        application.atsAssessment = ATSCompatibilityAssessment(
            overallScore: 72, keywordScore: 58, sectionScore: 100, contactScore: 80, formatScore: 95,
            matchedKeywords: ["Go", "PostgreSQL", "Redis"],
            missingKeywords: ["Kubernetes", "Terraform", "GraphQL"],
            skillsPromotionKeywords: ["payments"],
            criticalFindings: ["Kubernetes is not in your resume"],
            warningFindings: ["Payments is not in your skills"],
            contactWarningFindings: ["No phone number in your contact details"],
            hasExperienceSection: true, hasEducationSection: true, hasSkillsSection: true,
            status: .ready,
            resumeSourceKind: resumeSource == nil ? nil : .masterResume,
            resumeSourceRevisionID: resumeSource?.masterRevisionID,
            resumeSourceFingerprint: ATSCompatibilityScoringService.resumeSourceFingerprint(for: resumeSource),
            jobDescriptionHash: ATSCompatibilityScoringService.jobDescriptionHash(for: application),
            scoringVersion: ATSCompatibilityScoringService.scoringVersion,
            scoredAt: Date()
        )
        application.overviewMarkdown = "Marcus cares most about incident handling, so lead with the March outage story. Ask how on-call is shared."
        let attachments = ApplicationAttachmentStorageService()
        _ = try? attachments.createLinkAttachment(title: "Payments team engineering blog", urlString: "https://example.com/blog", for: application, in: context)
        _ = try? attachments.createNoteAttachment(title: "Questions for Marcus", body: "How is on-call shared?", for: application, in: context)

        func requirement(
            _ text: String,
            _ category: PrepRequirementCategory,
            _ importance: PrepRequirementImportance,
            _ status: PrepMatchStatus,
            evidence: String = "",
            verified: Bool = true,
            note: String = ""
        ) -> SkillGapRequirementDraft {
            SkillGapRequirementDraft(
                text: text, category: category, importance: importance, jobQuote: text,
                status: status, resumeEvidence: evidence, evidenceVerified: verified, note: note
            )
        }

        let analysis = SkillGapAnalysisDraft(
            roleSummary: "A senior backend role on a payments team. It weighs Go depth and running services on Kubernetes most.",
            requirements: [
                requirement("5+ years of Go", .technical, .required, .covered, evidence: "Built payment APIs in Go serving 2M requests a day"),
                requirement("Strong PostgreSQL", .technical, .required, .covered, evidence: "Ran PostgreSQL migrations with zero downtime"),
                requirement("Production Kubernetes experience", .tooling, .required, .missing, note: "No container orchestration appears on the resume."),
                requirement("Terraform", .tooling, .required, .missing, note: "No infrastructure-as-code tools are listed."),
                requirement("Leading incident response", .experience, .required, .partial, evidence: "zero downtime", verified: false, note: "Reliability work is shown, but not leading incidents."),
                requirement("GraphQL", .technical, .preferred, .missing, note: "Only REST APIs are mentioned."),
                requirement("Kafka", .tooling, .preferred, .missing, note: "No event streaming experience is shown.")
            ]
        )

        let targetDate = Calendar.current.date(byAdding: .day, value: 21, to: Date())

        guard let plan = try? PrepPlanService.createPlan(
            from: analysis,
            companyName: "Northwind",
            role: "Senior Backend Engineer",
            jobURL: "https://example.com/jobs/senior-backend-engineer",
            jobDescription: jobDescription,
            resumeRevisionID: revision?.id,
            targetDate: targetDate,
            hoursPerWeek: 6,
            application: application,
            in: context
        ) else { return }

        let levels: [String: PrepUserLevel] = [
            "Production Kubernetes experience": .newToMe,
            "Terraform": .knowIt,
            "Leading incident response": .someExposure,
            "GraphQL": .newToMe,
            "Kafka": .skip
        ]
        for gap in plan.gaps {
            gap.userLevel = levels[gap.text] ?? .unreviewed
        }

        let inputs = PrepPlanService.planInputs(for: plan)
        func id(_ text: String) -> Int { inputs.first { $0.text == text }?.id ?? -1 }

        let draft = PrepPlanDraft(
            summary: "Spend most of the three weeks on Kubernetes, the biggest must-have gap. Incident response needs stories more than study. GraphQL will not fit unless you add hours.",
            gaps: [
                PrepGapPlanDraft(
                    id: id("Production Kubernetes experience"),
                    strategy: .learn,
                    targetLevel: "can do with docs",
                    steps: [
                        PrepStepDraft(title: "Read the Workloads section of the official Kubernetes docs", detail: "Pods, Deployments, Services. Done when you can sketch how a request reaches a pod.", kind: .study, hours: 3),
                        PrepStepDraft(title: "Deploy your Go API to a local cluster", detail: "Use kind or minikube. Done when a rolling update completes with no dropped requests.", kind: .exercise, hours: 4),
                        PrepStepDraft(title: "Add health probes, resource limits and an autoscaler", detail: "Break a probe on purpose and watch the rollout stall.", kind: .exercise, hours: 3),
                        PrepStepDraft(title: "Explain a failed rollout out loud", detail: "Ten minutes, recorded. Cover what you would check first.", kind: .mock, hours: 1)
                    ],
                    proofProject: "A public repo that deploys a small Go payment API to Kubernetes with probes, limits and autoscaling.",
                    likelyQuestions: ["How does a rolling update work?", "A pod is crash-looping. What do you check?", "How do you size resource requests?"],
                    honestAnswer: "I have not run Kubernetes in production. I have deployed my own Go service to a local cluster with probes and autoscaling, and I ran zero-downtime database migrations at Acme, so the rollout concerns are familiar."
                ),
                PrepGapPlanDraft(
                    id: id("Leading incident response"),
                    strategy: .practise,
                    targetLevel: "can discuss",
                    steps: [
                        PrepStepDraft(title: "Write up two incidents you worked on", detail: "Timeline, your role, what changed afterwards.", kind: .study, hours: 2),
                        PrepStepDraft(title: "Practise telling one as a five-minute story", detail: "Lead with the customer impact.", kind: .mock, hours: 1)
                    ],
                    proofProject: "",
                    likelyQuestions: ["Tell me about an outage you handled.", "How do you run a post-incident review?"],
                    honestAnswer: "I have been a responder rather than the incident lead. I can walk through two incidents where I owned the fix and the follow-up."
                ),
                PrepGapPlanDraft(
                    id: id("GraphQL"),
                    strategy: .learn,
                    targetLevel: "can discuss",
                    steps: [
                        PrepStepDraft(title: "Work through the official GraphQL learn pages", detail: "Schemas, resolvers and the N+1 problem.", kind: .study, hours: 4),
                        PrepStepDraft(title: "Put a GraphQL layer over your payment API", detail: "Two queries and one mutation.", kind: .project, hours: 6)
                    ],
                    proofProject: "A GraphQL endpoint over the sample payment API.",
                    likelyQuestions: ["When would you pick GraphQL over REST?"],
                    honestAnswer: "I have built REST APIs and have only studied GraphQL so far."
                )
            ]
        )
        _ = try? PrepPlanService.applyPlan(draft, inputs: inputs, to: plan, in: context)

        // AI calls for AI spend, including one model with no price.
        let calls: [(AIUsageFeature, AIProvider, String, Int, Double?, Double)] = [
            (.resumeTailoring, .anthropic, "claude-sonnet-4-5", 8_412, 0.09, 1),
            (.interviewPrep, .anthropic, "claude-sonnet-4-5", 6_930, 0.07, 2),
            (.jobMatchScoring, .anthropic, "claude-3-5-haiku-latest", 4_105, 0.01, 20),
            (.jobParsing, .openAI, "gpt-5-mini", 5_220, 0.02, 44),
            (.followUpDraft, .openAI, "tour-unpriced-model", 2_380, nil, 70)
        ]
        for (feature, provider, model, tokens, cost, hoursAgo) in calls {
            let finished = Date().addingTimeInterval(-hoursAgo * 3600)
            context.insert(AIUsageRecord(
                feature: feature, providerID: provider.providerID, model: model, requestStatus: .succeeded,
                promptTokens: tokens * 3 / 4, completionTokens: tokens / 4, totalTokens: tokens, totalCostUSD: cost,
                applicationID: application.id, startedAt: finished.addingTimeInterval(-4), finishedAt: finished
            ))
        }
        plan.gaps.first { $0.text == "Production Kubernetes experience" }?.sortedSteps.first?.setCompleted(true)

        // A second plan that still waits for gap review.
        _ = try? PrepPlanService.createPlan(
            from: SkillGapAnalysisDraft(
                roleSummary: "A platform role that weighs infrastructure automation.",
                requirements: [
                    requirement("Go services", .technical, .required, .covered, evidence: "Built payment APIs in Go serving 2M requests a day"),
                    requirement("AWS networking", .tooling, .required, .missing, note: "No cloud networking is shown."),
                    requirement("On-call leadership", .experience, .preferred, .partial, evidence: "zero downtime", note: "Reliability is shown, leadership is not.")
                ]
            ),
            companyName: "Globex",
            role: "Platform Engineer",
            jobURL: nil,
            jobDescription: "Platform engineer with Go and AWS networking.",
            resumeRevisionID: revision?.id,
            targetDate: nil,
            hoursPerWeek: 4,
            in: context
        )

        try? context.save()
        #endif
    }
}
