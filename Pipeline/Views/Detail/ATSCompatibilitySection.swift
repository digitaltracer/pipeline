import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

struct ATSCompatibilitySection: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ResumeMasterRevision.createdAt, order: .reverse) private var resumeRevisions: [ResumeMasterRevision]

    let application: JobApplication
    let settingsViewModel: SettingsViewModel
    let onGenerateFixes: (ATSCompatibilityAssessment) -> Void
    let onGenerateQuickFixes: (ATSCompatibilityAssessment) -> Void

    @State private var isRefreshing = false
    @State private var showsHistory = false
    @State private var showsPasses = false

    private var currentMasterRevision: ResumeMasterRevision? {
        resumeRevisions.first(where: \.isCurrent) ?? resumeRevisions.first
    }

    private var assessment: ATSCompatibilityAssessment? {
        application.atsAssessment
    }

    private var preferredResumeSource: ResumeSourceSelection? {
        try? ResumeStoreService.preferredResumeSource(for: application, in: modelContext)
    }

    private var isStale: Bool {
        guard let assessment else { return false }
        return ATSCompatibilityScoringService.isStale(
            assessment,
            application: application,
            resumeSource: preferredResumeSource
        )
    }

    private var refreshTaskKey: String {
        [
            application.id.uuidString,
            application.jobDescription ?? "",
            application.sortedResumeSnapshots.first?.id.uuidString ?? "no-snapshot",
            currentMasterRevision?.id.uuidString ?? "no-master",
            assessment?.updatedAt.timeIntervalSinceReferenceDate.description ?? "no-assessment"
        ].joined(separator: "|")
    }

    private var latestScanRuns: [ATSCompatibilityScanRun] {
        Array(application.sortedATSScanRuns.prefix(4))
    }

    private var visibleMatchedKeywords: [String] {
        guard let assessment else { return [] }
        let promoted = Set(assessment.skillsPromotionKeywords)
        return assessment.matchedKeywords.filter { !promoted.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ApplicationSectionHeader(title: "Resume screening") {
                Button {
                    Task { await refreshIfNeeded(force: true, trigger: .manualRescan) }
                } label: {
                    HStack(spacing: 6) {
                        if isRefreshing { ProgressView().controlSize(.mini) } else { Icon(.refresh, size: 14) }
                        Text(isRefreshing ? "Scanning…" : (isStale ? "Refresh scan" : "Re-scan"))
                    }
                }
                .buttonStyle(.quiet)
                .controlSize(.small)
                .disabled(isRefreshing)
                .interactiveHandCursor()
            }
            statusContent
        }
        .task(id: refreshTaskKey) {
            await refreshIfNeeded(force: false, trigger: .autoViewRefresh)
        }
    }

    @ViewBuilder
    private var statusContent: some View {
        if let assessment {
            switch assessment.status {
            case .ready:
                scoreSummary(assessment)
                componentGrid(assessment)
                if let summary = normalized(assessment.summary) {
                    Text(summary)
                        .typography(.body)
                        .foregroundStyle(DS.Colors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                findingsList(assessment)
                ApplicationChipGroup(title: "Missing from the resume", values: assessment.missingKeywords, kind: .missing)
                ApplicationChipGroup(title: "In the resume but not in skills", values: assessment.skillsPromotionKeywords, kind: .missing)
                ApplicationChipGroup(title: "In your skills", values: visibleMatchedKeywords, kind: .have)
                actionRow(assessment)
                historySection
            case .blocked:
                ApplicationStateLine(
                    text: assessment.lastErrorMessage
                        ?? assessment.blockedReason?.message
                        ?? "ATS analysis is missing the inputs required to run.",
                    tone: .warning
                )
            case .failed:
                ApplicationStateLine(text: assessment.lastErrorMessage ?? "ATS analysis failed.", tone: .failure)
            }
        } else {
            ApplicationStateLine(text: preferredResumeSource.map { "No scan yet. It will use \($0.label)." } ?? "No ATS scan has been generated yet.")
        }
    }

    private func scoreSummary(_ assessment: ATSCompatibilityAssessment) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            if let score = assessment.overallScore {
                HStack(spacing: DS.Spacing.ms) {
                    Text("\(score) of 100")
                        .typography(.body)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(DS.Colors.ink)
                    ProgressBar(value: Double(score) / 100)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Screening score \(score) of 100")
            }
            Text(provenanceText(for: assessment))
                .typography(.caption)
                .foregroundStyle(DS.Colors.ink3)
        }
    }

    private func componentGrid(_ assessment: ATSCompatibilityAssessment) -> some View {
        Grid(horizontalSpacing: DS.Spacing.ml, verticalSpacing: 0) {
            GridRow {
                gridCell("Keywords", assessment.keywordScore)
                gridCell("Sections", assessment.sectionScore)
            }
            GridRow {
                gridCell("Contact", assessment.contactScore)
                gridCell("Format", assessment.formatScore)
            }
        }
        .overlay(alignment: .top) { Hairline() }
    }

    private func gridCell(_ title: String, _ score: Int?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).typography(.footnote).foregroundStyle(DS.Colors.ink2)
            Spacer(minLength: DS.Spacing.sm)
            Text(score.map(String.init) ?? "—")
                .typography(.body)
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(DS.Colors.ink)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }

    private struct Finding: Hashable {
        let level: ApplicationFindingRow.Level
        let title: String
        let detail: String
    }

    /// Critical, then warnings, then passes; a line already listed is not repeated.
    private func findings(for assessment: ATSCompatibilityAssessment) -> [Finding] {
        var list: [Finding] = []
        var seen = Set<String>()
        func add(_ level: ApplicationFindingRow.Level, _ title: String, _ detail: String) {
            let key = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, seen.insert(key.lowercased()).inserted else { return }
            list.append(Finding(level: level, title: key, detail: detail))
        }
        let compliance = [
            (state: contactState(for: assessment), detail: contactDetail(for: assessment)),
            (state: sectionState(for: assessment), detail: sectionDetail(for: assessment)),
            (state: formatState(for: assessment), detail: formatDetail(for: assessment))
        ]
        assessment.criticalFindings.forEach { add(.critical, $0, "Fix this first") }
        compliance.filter { $0.state == .critical }.forEach { add(.critical, $0.detail, "Fix this first") }
        assessment.warningFindings.forEach { add(.warning, $0, "Worth fixing") }
        compliance.filter { $0.state == .warning }.forEach { add(.warning, $0.detail, "Worth fixing") }
        assessment.keywordEvidenceSummary.forEach { add(.warning, $0, "Worth backing up with an example") }
        passes(for: assessment).forEach { add(.pass, $0, "Passed") }
        return list
    }

    @ViewBuilder
    private func findingsList(_ assessment: ATSCompatibilityAssessment) -> some View {
        let list = findings(for: assessment)
        let problems = list.filter { $0.level != .pass }
        let passes = list.filter { $0.level == .pass }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if !problems.isEmpty { ApplicationSubheading("To fix") }
                ForEach(problems, id: \.self) { findingRow($0) }
                if !passes.isEmpty {
                    Button { showsPasses.toggle() } label: {
                        HStack(spacing: DS.Spacing.sm) {
                            Icon(.check, size: 14)
                            Text(passes.count == 1 ? "1 check passed" : "\(passes.count) checks passed").fontWeight(.semibold)
                            Spacer()
                            Icon(.expand, size: 12).rotationEffect(.degrees(showsPasses ? 180 : 0))
                        }
                        .typography(.body)
                        .foregroundStyle(DS.Colors.ink2)
                        .frame(minHeight: DS.dense(48, mac: 40))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(showsPasses ? "Shown" : "Hidden")
                    .accessibilityIdentifier("checks-passed")
                    .interactiveHandCursor()
                    if showsPasses { ForEach(passes, id: \.self) { findingRow($0) } }
                }
            }
        }
    }

    private func findingRow(_ finding: Finding) -> some View {
        ApplicationFindingRow(level: finding.level, title: finding.title, detail: finding.detail)
            .overlay(alignment: .bottom) { Hairline() }
    }

    private func actionRow(_ assessment: ATSCompatibilityAssessment) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Button {
                onGenerateFixes(assessment)
            } label: {
                HStack(spacing: 8) {
                    Icon(.ai, size: 16)
                    Text("Generate fixes")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.ink)
            .interactiveHandCursor()

            if !assessment.skillsPromotionKeywords.isEmpty {
                Button {
                    onGenerateQuickFixes(assessment)
                } label: {
                    Text("Add keywords to skills").frame(maxWidth: .infinity)
                }
                .buttonStyle(.quiet)
                .interactiveHandCursor()
            }

            if isStale {
                ApplicationStateLine(text: "This scan is out of date because the job description, resume source or scorer changed.")
            }
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private var historySection: some View {
        if !latestScanRuns.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    showsHistory.toggle()
                } label: {
                    HStack(spacing: DS.Spacing.ms) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Recent scans").typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                            Text(historySubtitle).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Icon(.forward, size: 16)
                            .foregroundStyle(DS.Colors.ink3)
                            .rotationEffect(.degrees(showsHistory ? 90 : 0))
                    }
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showsHistory ? "Expanded" : "Collapsed")
                .interactiveHandCursor()

                if showsHistory {
                    ForEach(Array(latestScanRuns.enumerated()), id: \.element.id) { index, run in
                        historyRow(run, previous: latestScanRuns[safe: index + 1])
                            .overlay(alignment: .top) { Hairline() }
                    }
                }
            }
            .overlay(alignment: .top) { Hairline() }
            .overlay(alignment: .bottom) { Hairline() }
        }
    }

    private var historySubtitle: String {
        let count = application.sortedATSScanRuns.count
        var text = "\(count) scan\(count == 1 ? "" : "s")"
        if let latest = latestScanRuns.first {
            text += " · latest " + (latest.scoredAt ?? latest.createdAt).formatted(.dateTime.day().month(.abbreviated))
        }
        return text
    }

    private func historyRow(_ run: ATSCompatibilityScanRun, previous: ATSCompatibilityScanRun?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(run.scanTrigger.title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                Spacer()
                Text(scoreDeltaText(for: run, previous: previous))
                    .typography(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.ink)
            }
            Text([historyTimestamp(for: run), changeSummary(for: run, previous: previous)].compactMap { $0 }.joined(separator: " · "))
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
        }
        .padding(.vertical, 10)
    }

    private func passes(for assessment: ATSCompatibilityAssessment) -> [String] {
        var passes: [String] = []
        if contactState(for: assessment) == .success { passes.append("Your contact details can be read") }
        if sectionState(for: assessment) == .success { passes.append("Experience, education and skills are where they are expected") }
        if formatState(for: assessment) == .success { passes.append("The layout can be read") }
        if !visibleMatchedKeywords.isEmpty {
            let count = visibleMatchedKeywords.count
            passes.append(count == 1 ? "1 keyword from the posting is in your resume" : "\(count) keywords from the posting are in your resume")
        }
        return passes
    }


    private func contactState(for assessment: ATSCompatibilityAssessment) -> ATSFindingSeverity {
        if !assessment.contactCriticalFindings.isEmpty {
            return .critical
        }
        if !assessment.contactWarningFindings.isEmpty {
            return .warning
        }
        return .success
    }

    private func contactDetail(for assessment: ATSCompatibilityAssessment) -> String {
        if let critical = assessment.contactCriticalFindings.first {
            return critical
        }
        if let warning = assessment.contactWarningFindings.first {
            return warning
        }
        return "Email and phone parsed correctly."
    }

    private func sectionState(for assessment: ATSCompatibilityAssessment) -> ATSFindingSeverity {
        if assessment.hasExperienceSection && assessment.hasEducationSection && assessment.hasSkillsSection {
            return .success
        }
        return .warning
    }

    private func sectionDetail(for assessment: ATSCompatibilityAssessment) -> String {
        if assessment.sectionFindings.isEmpty {
            return "Experience, Education, and Skills were detected."
        }
        return assessment.sectionFindings.joined(separator: " ")
    }

    private func formatState(for assessment: ATSCompatibilityAssessment) -> ATSFindingSeverity {
        if !assessment.formatCriticalFindings.isEmpty {
            return .critical
        }
        if !assessment.formatWarningFindings.isEmpty {
            return .warning
        }
        return .success
    }

    private func formatDetail(for assessment: ATSCompatibilityAssessment) -> String {
        if let critical = assessment.formatCriticalFindings.first {
            return critical
        }
        if let warning = assessment.formatWarningFindings.first {
            return warning
        }
        return "JSON-first ATS checks passed for Pipeline export assumptions."
    }

    private func scoreDeltaText(for run: ATSCompatibilityScanRun, previous: ATSCompatibilityScanRun?) -> String {
        guard let score = run.overallScore else {
            return run.status == .failed ? "Failed" : run.status.title
        }
        guard let previousScore = previous?.overallScore else {
            return "\(score)%"
        }
        let delta = score - previousScore
        if delta == 0 {
            return "\(score)%"
        }
        let sign = delta > 0 ? "+" : ""
        return "\(score)% (\(sign)\(delta))"
    }

    private func historyTimestamp(for run: ATSCompatibilityScanRun) -> String {
        let date = run.scoredAt ?? run.createdAt
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func changeSummary(for run: ATSCompatibilityScanRun, previous: ATSCompatibilityScanRun?) -> String? {
        guard let previous else { return "Initial persisted ATS scan." }
        var reasons: [String] = []

        if run.jobDescriptionHash != previous.jobDescriptionHash {
            reasons.append("JD changed")
        }
        if run.resumeSourceFingerprint != previous.resumeSourceFingerprint {
            reasons.append("Resume changed")
        }
        if run.scoringVersion != previous.scoringVersion {
            reasons.append("Scorer updated")
        }
        if run.warningFindings != previous.warningFindings || run.criticalFindings != previous.criticalFindings {
            reasons.append("Findings changed")
        }

        if reasons.isEmpty {
            return "Inputs matched the prior scan."
        }
        return reasons.joined(separator: " • ")
    }

    private func normalized(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// "Scanned 24 Nov. Using your master resume."
    private func provenanceText(for assessment: ATSCompatibilityAssessment) -> String {
        var parts: [String] = []
        if let scoredAt = assessment.scoredAt {
            parts.append((isStale ? "Out of date, scanned " : "Scanned ") + scoredAt.formatted(.dateTime.day().month(.abbreviated)))
        }
        if let sourceKind = assessment.resumeSourceKind {
            parts.append("Using your \(sourceKind.title.lowercased())")
        } else if let source = preferredResumeSource {
            parts.append("Using your \(source.label.lowercased())")
        }
        return parts.joined(separator: ". ") + "."
    }

    @MainActor
    private func refreshIfNeeded(force: Bool, trigger: ATSScanTrigger) async {
        isRefreshing = true
        defer { isRefreshing = false }
        await ATSCompatibilityCoordinator.shared.refresh(
            application: application,
            modelContext: modelContext,
            settingsViewModel: settingsViewModel,
            force: force,
            trigger: trigger
        )
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private extension ATSAssessmentStatus {
    var title: String {
        switch self {
        case .ready:
            return "Ready"
        case .blocked:
            return "Blocked"
        case .failed:
            return "Failed"
        }
    }
}
