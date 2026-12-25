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

    static let cannedAIArgument = "-uiTestCannedAI"

    /// True when the tour also asked for made-up AI replies, which stand in for a saved key.
    static var usesCannedAI: Bool {
        usesIsolatedStore && ProcessInfo.processInfo.arguments.contains(cannedAIArgument)
    }

    /// The share-sheet walk: the store is a file the share panel can open, and the panel uses the tour's queue.
    static let shareTourArgument = "-uiTestShareTour"
    /// Carries on with the store and queue of the launch before, as when the app is opened after sharing.
    static let keepShareTourArgument = "-uiTestKeepShareTour"

    static var usesShareTour: Bool {
        #if targetEnvironment(simulator)
        return usesIsolatedStore && ProcessInfo.processInfo.arguments.contains(shareTourArgument)
        #else
        return false
        #endif
    }

    static var sharesWithAppLock: Bool { usesShareTour && ProcessInfo.processInfo.arguments.contains("-uiTestShareAppLock") }
    #if DEBUG
    /// Which canned service answers: a working one, one without the model, or one that is down.
    static var cannedAIKey: String {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-uiTestRefuseAI") { return CannedAI.refusedKey }
        if arguments.contains("-uiTestScoringDown") { return CannedAI.scoringDownKey }
        return arguments.contains("-uiTestAIDown") ? CannedAI.downKey : CannedAI.key
    }
    #endif

    /// The share walk's store, or nil when this launch isn't one.
    static func shareTourContainer() throws -> ModelContainer? {
        #if DEBUG && targetEnvironment(simulator)
        guard usesShareTour else { return nil }
        let keeps = ProcessInfo.processInfo.arguments.contains(keepShareTourArgument)
        SharePanelTour.begin(keepingData: keeps, apiKey: cannedAIKey)
        guard let tour = SharePanelTour.current else { return nil }
        let container = try SharedContainer.makeModelContainer(at: tour.storeURL)
        if !keeps { seedSampleData(in: ModelContext(container)) }
        return container
        #else
        return nil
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

    // MARK: AI providers

    static let sampleKeysArgument = "-uiTestAIKeys"

    /// Keys and choices that last as long as the tour: none, a canned one, or three sample keys with `-uiTestAIKeys`.
    static let aiStore: AISetupStore = {
        let name = "pipeline-tour-ai"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        let store = AISetupStore(defaults: defaults, keys: InMemoryAIKeys())
        #if DEBUG
        var setup = AISetup()
        func add(_ provider: AIProvider, _ title: String, _ key: String, _ models: [String], address: String = "") -> AIConnection {
            let connection = AIConnection(provider: provider, name: title, address: address, key: key, models: models, modelsCheckedAt: Date())
            try? store.keys.saveAIKey(key, for: connection.id)
            setup.add(connection)
            return connection
        }
        if usesIsolatedStore, ProcessInfo.processInfo.arguments.contains("-uiTestGatewayOnly") {
            _ = add(.custom, "Work gateway", "sample-4kQz", ["gpt-6-luna", "gpt-6.2-sol"], address: "llm.example.com")
            _ = add(.custom, "Chat only", "sample-7xYz", ["llama-4"], address: "chat.example.com")
        } else if usesIsolatedStore, ProcessInfo.processInfo.arguments.contains(sampleKeysArgument) {
            let gateway = add(.custom, "Work gateway", "sample-4kQz", ["claude-haiku-5-5", "claude-opus-5-6", "claude-sonnet-5-6", "gemini-4-neon", "gpt-6-luna"], address: "llm.example.com")
            let anthropic = add(.anthropic, "Anthropic", "sample-9fTa", AIProvider.anthropic.defaultModels)
            let openAI = add(.openAI, "OpenAI", "sample-2mLd", AIProvider.openAI.defaultModels)
            setup.choose(AIModelChoice(connectionID: gateway.id, model: "claude-haiku-5-5"), for: .reading)
            // A model the key no longer lists, to show how that reads.
            setup.choose(AIModelChoice(connectionID: anthropic.id, model: "claude-sonnet-4-5"), for: .writing)
            setup.choose(AIModelChoice(connectionID: openAI.id, model: "gpt-6.3-astra"), for: .research)
            setup.backup = AIModelChoice(connectionID: anthropic.id, model: "claude-sonnet-5-6")
            var searching = openAI
            searching.webSearch = ["gpt-6.3-astra": true]
            setup.update(searching)
        } else if usesCannedAI, !ProcessInfo.processInfo.arguments.contains("-uiTestNoAIKey") {
            _ = add(.openAI, "OpenAI", cannedAIKey, AIProvider.openAI.defaultModels)
        }
        store.save(setup)
        #endif
        return store
    }()

    // MARK: Imports waiting for review

    static let pendingImportsArgument = "-uiTestPendingImports"

    /// Two imports on the review screen's throwaway waiting list: one that reads cleanly against the sample data and
    /// one with mistakes. Only with `-uiTestPendingImports`, so other tour runs don't open the review screen.
    static func seedPendingImports(in defaults: UserDefaults?) {
        #if DEBUG
        guard usesIsolatedStore, ProcessInfo.processInfo.arguments.contains(pendingImportsArgument) else { return }
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        func local(days: Int, hour: Int? = nil) -> String {
            let day = calendar.date(byAdding: .day, value: days, to: Date()) ?? Date()
            guard let hour else { return formatter.string(from: day) }
            return formatter.string(from: calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day)
        }
        // The Northwind interview matches the seeded one four days out, so it shows as already on the timeline.
        let readable = """
        {
          "pipelineImport": 1,
          "source": { "kind": "email", "ref": "tour-inbox", "receivedAt": "\(local(days: 0, hour: 9))" },
          "items": [
            { "type": "interview", "match": { "company": "Contoso", "role": "Platform Engineer" },
              "stage": "finalRound", "scheduledAt": "\(local(days: 6, hour: 15))", "durationMinutes": 60,
              "with": ["Priya Shah", "Dan Brooks"], "evidence": "Could you join us for a final round next week at 3 pm?" },
            { "type": "contact", "match": { "company": "Contoso" },
              "fullName": "Priya Shah", "email": "priya@contoso.example", "title": "Technical Recruiter", "role": "recruiter" },
            { "type": "activity", "match": { "company": "Contoso" }, "kind": "email", "occurredAt": "\(local(days: 0, hour: 9))",
              "subject": "Final round", "summary": "Invited to a final round with the platform team.", "contactEmail": "priya@contoso.example" },
            { "type": "followUp", "match": { "company": "Contoso" }, "date": "\(local(days: 8).prefix(10))" },
            { "type": "interview", "match": { "company": "Northwind" }, "stage": "technicalRound2",
              "scheduledAt": "\(local(days: 4))", "evidence": "Looking forward to your second technical round." },
            { "type": "status", "match": { "company": "Litware", "role": "Senior Backend Engineer, Payments" },
              "status": "interviewing", "evidence": "We'd like to move you to the interview stage." }
          ]
        }
        """
        let mistaken = """
        Here is your Pipeline import:
        { "pipelineImport": 1, "source": { "kind": "email", "ref": "tour-mistakes" },
          "items": [
            { "type": "status", "match": { "company": "Fabrikam" }, "status": "phone screen", "evidence": "Let's talk on Friday." },
            { "type": "interview", "match": { "company": "Fabrikam" }, "scheduledAt": "2026-12-11", "salaryRange": "150k" }
          ] }
        """
        let now = Date()
        _ = try? PendingPipelineImportService.enqueue(
            PendingPipelineImport(json: mistaken, origin: .paste, createdAt: now.addingTimeInterval(-3 * 3600)), in: defaults
        )
        _ = try? PendingPipelineImportService.enqueue(
            PendingPipelineImport(json: readable, origin: .assistant, createdAt: now.addingTimeInterval(-20 * 60)), in: defaults
        )
        #endif
    }

    static let quietDayArgument = "-uiTestQuietDay"
    static let noApplicationsArgument = "-uiTestNoApplications"

    /// Today with nothing due: saved jobs to suggest, one gone quiet, and dates ahead.
    private static func seedQuietDay(in context: ModelContext) {
        #if DEBUG
        func day(_ days: Int, hour: Int = 10) -> Date {
            let date = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
            return Calendar.current.date(bySettingHour: hour, minute: 30, second: 0, of: date) ?? date
        }
        func saved(_ company: String, _ role: String, score: Int, savedDaysAgo: Int, pay: Int, deadline: Date? = nil) {
            let application = JobApplication(companyName: company, role: role, location: "Remote", jobDescription: "\(role) at \(company).", salaryMin: pay, salaryMax: pay)
            application.createdAt = day(-savedDaysAgo)
            application.applicationDeadline = deadline
            application.matchAssessment = JobMatchAssessment(
                overallScore: score, skillsScore: score, experienceScore: score, salaryScore: score, locationScore: score,
                status: .ready, resumeRevisionID: nil,
                jobDescriptionHash: JobMatchScoringService.jobDescriptionHash(for: application),
                preferencesFingerprint: SettingsViewModel().jobMatchPreferences.fingerprint,
                scoringVersion: JobMatchScoringService.scoringVersion, scoredAt: Date()
            )
            context.insert(application)
        }
        saved("Acme", "Product Designer", score: 88, savedDaysAgo: 9, pay: 128_000)
        saved("Fabrikam", "Design Engineer", score: 71, savedDaysAgo: 4, pay: 145_000)
        saved("Initech", "Design Lead", score: 74, savedDaysAgo: 3, pay: 171_000, deadline: day(9))
        context.insert(JobApplication(companyName: "Globex", role: "Senior Designer", location: "Berlin", status: .applied, salaryMin: 112_000, salaryMax: 118_000, appliedDate: day(-16)))
        let northwind = JobApplication(companyName: "Northwind", role: "Product Designer", location: "Remote", status: .applied, salaryMin: 150_000, salaryMax: 170_000, appliedDate: day(-9))
        context.insert(northwind)
        context.insert(ApplicationTask(title: "Send the portfolio link", dueDate: day(5), application: northwind))
        let umbrella = JobApplication(companyName: "Umbrella", role: "Staff Designer", location: "London", status: .interviewing, salaryMin: 200_000, salaryMax: 210_000, appliedDate: day(-12))
        context.insert(umbrella)
        context.insert(ApplicationActivity(kind: .interview, occurredAt: day(11), application: umbrella, interviewStage: .technicalRound2, scheduledDurationMinutes: 45))
        try? context.save()
        #endif
    }

    static func seedSampleData(in context: ModelContext) {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains(noApplicationsArgument) { return }
        if arguments.contains(quietDayArgument) { return seedQuietDay(in: context) }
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
        // Marked as imported so the tour shows how an assistant's entry reads on the timeline.
        let interview = ApplicationActivity(
            kind: .interview,
            occurredAt: Calendar.current.date(byAdding: .day, value: 4, to: Date()) ?? Date(),
            application: application,
            interviewStage: .technicalRound2,
            scheduledDurationMinutes: 45
        )
        interview.importOrigin = .assistant
        context.insert(interview)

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

        // AI calls for AI spend, including one model with no price, a second key and calls from before keys were recorded.
        let main = AIKeyLabel(name: "Anthropic", ending: "9fTa"), other = AIKeyLabel(name: "Side project", ending: "k2Qd")
        let calls: [(AIUsageFeature, AIProvider, String, AIKeyLabel?, Int, Double?, Double)] = [
            (.resumeTailoring, .anthropic, "claude-sonnet-4-5", main, 8_412, 0.09, 1),
            (.interviewPrep, .anthropic, "claude-sonnet-4-5", other, 6_930, 0.07, 2),
            (.jobMatchScoring, .anthropic, "claude-3-5-haiku-latest", main, 4_105, 0.01, 20),
            (.jobParsing, .openAI, "gpt-5-mini", nil, 5_220, 0.02, 44),
            (.followUpDraft, .openAI, "tour-unpriced-model", nil, 2_380, nil, 70)
        ]
        for (feature, provider, model, key, tokens, cost, hoursAgo) in calls {
            let finished = Date().addingTimeInterval(-hoursAgo * 3600)
            context.insert(AIUsageRecord(
                feature: feature, providerID: provider.providerID, model: model, key: key, requestStatus: .succeeded,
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

        // MARK: Import receipts for Settings › Claude
        let receipts: [(PipelineImportItemType, PipelineImportOrigin, String, Double)] = [
            (.interview, .assistant, "Added Technical round 2 for Northwind", 0.4),
            (.contact, .assistant, "Added Priya Shah, recruiter at Northwind", 0.5),
            (.followUp, .paste, "Set a follow-up for Northwind on Friday", 26),
            (.application, .file, "Saved Senior Backend Engineer at Northwind", 75)
        ]
        for (index, (type, origin, summary, hoursAgo)) in receipts.enumerated() {
            context.insert(PipelineImportReceipt(
                sourceKey: "tour-\(index)", itemKey: "tour-\(index)", itemType: type, origin: origin,
                applicationID: application.id, summary: summary, appliedAt: Date().addingTimeInterval(-hoursAgo * 3600)
            ))
        }

        try? context.save()
        #endif
    }
}
