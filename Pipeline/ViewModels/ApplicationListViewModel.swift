import Foundation
import SwiftData
import SwiftUI
import PipelineKit

@Observable
final class ApplicationListViewModel {
    var searchText: String = ""
    var selectedFilter: PipelineFilter = .all
    var sortOrder: SortOrder = .matchScore
    /// Set by clicking the sorted column again on the Mac.
    var isSortReversed = false
    var matchScoreFilter: MatchScoreFilter = .all
    var grouping: Grouping = .none

    enum SortOrder: String, CaseIterable {
        case matchScore, updatedAt, createdAt, companyName, appliedDate, priority
        // Mac columns only.
        case role, location, stage

        /// The iPhone has no column headings, so it lists these.
        static let menuOptions: [SortOrder] = [.matchScore, .updatedAt, .createdAt, .companyName, .appliedDate, .priority]
    }

    enum Grouping: String, CaseIterable {
        case none, match, stage, company
    }

    enum MatchScoreFilter: String, CaseIterable {
        case all = "All Scores"
        case high = "80+"
        case medium = "60-79"
        case low = "<60"
        case unscored = "Unscored"
        case stale = "Stale"

        /// The headings when grouped by match, best first; unscored also takes scores that are out of date.
        static let bands: [MatchScoreFilter] = [.high, .medium, .low, .unscored]

        static func band(for score: Int?) -> MatchScoreFilter {
            guard let score else { return .unscored }
            return score >= 80 ? .high : score >= 60 ? .medium : .low
        }
    }

    // MARK: - Filtering

    func filterApplications(
        _ applications: [JobApplication],
        currentResumeRevisionID: UUID? = nil,
        matchPreferences: JobMatchPreferences = JobMatchPreferences(),
        includeInAllApplications: (JobApplication) -> Bool = { _ in true }
    ) -> [JobApplication] {
        let filtered = narrowed(applications, includeInAllApplications: includeInAllApplications).filter {
            matches(matchScoreFilter, $0, currentResumeRevisionID: currentResumeRevisionID, preferences: matchPreferences)
        }
        return sortApplications(filtered, currentResumeRevisionID: currentResumeRevisionID, preferences: matchPreferences)
    }

    /// How many applications each score choice would show under the current tab and search.
    func scoreCounts(
        in applications: [JobApplication],
        currentResumeRevisionID: UUID?,
        matchPreferences: JobMatchPreferences,
        includeInAllApplications: (JobApplication) -> Bool
    ) -> [MatchScoreFilter: Int] {
        let shown = narrowed(applications, includeInAllApplications: includeInAllApplications)
        return Dictionary(uniqueKeysWithValues: MatchScoreFilter.allCases.map { filter in
            (filter, shown.filter {
                matches(filter, $0, currentResumeRevisionID: currentResumeRevisionID, preferences: matchPreferences)
            }.count)
        })
    }

    /// The current tab and search, before the score filter.
    private func narrowed(
        _ applications: [JobApplication],
        includeInAllApplications: (JobApplication) -> Bool
    ) -> [JobApplication] {
        var filtered = applications
        if let status = selectedFilter.status {
            filtered = filtered.filter { $0.status == status }
        } else {
            filtered = filtered.filter(includeInAllApplications)
        }
        guard !searchText.isEmpty else { return filtered }
        let search = searchText.lowercased()
        return filtered.filter { app in
            app.companyName.lowercased().contains(search) ||
            app.role.lowercased().contains(search) ||
            app.location.lowercased().contains(search)
        }
    }

    // MARK: - Sorting

    /// Sorts by a column, or turns the order around when it is already sorted by it.
    func sort(by order: SortOrder) {
        if sortOrder == order {
            isSortReversed.toggle()
        } else {
            sortOrder = order
            isSortReversed = false
        }
    }

    private func sortApplications(
        _ applications: [JobApplication],
        currentResumeRevisionID: UUID?,
        preferences: JobMatchPreferences
    ) -> [JobApplication] {
        func byText(_ text: (JobApplication) -> String) -> [JobApplication] {
            applications.sorted { text($0).localizedCaseInsensitiveCompare(text($1)) == .orderedAscending }
        }

        let sorted: [JobApplication]
        switch sortOrder {
        case .updatedAt:
            sorted = applications.sorted { $0.updatedAt > $1.updatedAt }
        case .createdAt:
            sorted = applications.sorted { $0.createdAt > $1.createdAt }
        case .companyName:
            sorted = byText(\.companyName)
        case .role:
            sorted = byText(\.role)
        case .location:
            sorted = byText(\.location)
        case .stage:
            sorted = applications.sorted {
                let (lhs, rhs) = (Self.stageRank($0.status), Self.stageRank($1.status))
                return lhs == rhs ? $0.updatedAt > $1.updatedAt : lhs < rhs
            }
        case .appliedDate:
            sorted = applications.sorted { ($0.appliedDate ?? .distantPast) > ($1.appliedDate ?? .distantPast) }
        case .priority:
            sorted = applications.sorted { $0.priority.sortOrder < $1.priority.sortOrder }
        case .matchScore:
            // Each score hashes the job description, so read it once per job; jobs without one stay last either way.
            let scored = applications.map {
                (application: $0, score: freshScore(for: $0, currentResumeRevisionID: currentResumeRevisionID, preferences: preferences))
            }
            return scored.sorted { lhs, rhs in
                guard lhs.score != rhs.score else { return lhs.application.updatedAt > rhs.application.updatedAt }
                guard let left = lhs.score, let right = rhs.score else { return lhs.score != nil }
                return isSortReversed ? left < right : left > right
            }.map(\.application)
        }
        return isSortReversed ? sorted.reversed() : sorted
    }

    /// Furthest along first, then custom statuses, then closed ones.
    private static func stageRank(_ status: ApplicationStatus) -> Int {
        switch status {
        case .offered: 0
        case .interviewing: 1
        case .applied: 2
        case .saved: 3
        case .custom: 4
        case .rejected: 5
        case .archived: 6
        }
    }

    // MARK: - Grouping

    /// Splits sorted applications under headings, keeping their order inside each one.
    func sections(
        for applications: [JobApplication],
        currentResumeRevisionID: UUID?,
        preferences: JobMatchPreferences
    ) -> [PipelineSection] {
        guard !applications.isEmpty else { return [] }
        var sections: [PipelineSection]
        let groupedColumn: SortOrder
        switch grouping {
        case .none:
            return [PipelineSection(id: "all", applications: applications)]
        case .match:
            groupedColumn = .matchScore
            let byBand = Dictionary(grouping: applications) { application in
                MatchScoreFilter.band(for: freshScore(for: application, currentResumeRevisionID: currentResumeRevisionID, preferences: preferences))
            }
            sections = MatchScoreFilter.bands.compactMap { band in
                byBand[band].map { PipelineSection(id: "match-\(band)", title: band.bandTitle, detail: band == .unscored ? "" : band.title, applications: $0) }
            }
        case .stage:
            // One stage's own tab needs no heading repeating it.
            guard selectedFilter == .all else { return [PipelineSection(id: "all", applications: applications)] }
            groupedColumn = .stage
            sections = Dictionary(grouping: applications, by: \.status)
                .sorted {
                    let (lhs, rhs) = (Self.stageRank($0.key), Self.stageRank($1.key))
                    return lhs == rhs ? $0.key.displayName < $1.key.displayName : lhs < rhs
                }
                .map { status, applications in
                    PipelineSection(
                        id: "stage-\(status.rawValue)", title: status.displayName, detail: "\(applications.count)",
                        stage: DesignSystem.Stage(status), applications: applications
                    )
                }
        case .company:
            groupedColumn = .companyName
            sections = Dictionary(grouping: applications) { $0.companyName.trimmingCharacters(in: .whitespaces).lowercased() }
                .map { key, applications in
                    PipelineSection(id: "company-\(key)", title: applications[0].companyName, detail: "\(applications.count)", applications: applications)
                }
                .sorted { ($0.title ?? "").localizedCaseInsensitiveCompare($1.title ?? "") == .orderedAscending }
        }
        if isSortReversed, sortOrder == groupedColumn { sections.reverse() }
        return sections
    }

    // MARK: - Status Counts

    func statusCounts(
        from applications: [JobApplication],
        includeInAllApplications: (JobApplication) -> Bool = { _ in true }
    ) -> [PipelineFilter: Int] {
        var counts: [PipelineFilter: Int] = [.all: applications.filter(includeInAllApplications).count]
        for application in applications {
            counts[.status(application.status), default: 0] += 1
        }
        return counts
    }

    /// Statuses beyond the five stages that get their own chip: Archived, then custom statuses in use or defined.
    func extraStatuses(in applications: [JobApplication]) -> [ApplicationStatus] {
        let custom = Set(CustomValuesStore.customStatuses().map { ApplicationStatus(rawValue: $0) })
            .union(applications.map(\.status).filter { if case .custom = $0 { return true } else { return false } })
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        return [.archived] + custom
    }

    /// Scores out of date for the current resume or preferences.
    func staleScoreCount(
        in applications: [JobApplication],
        currentResumeRevisionID: UUID?,
        preferences: JobMatchPreferences
    ) -> Int {
        applications.filter { application in
            guard let assessment = application.matchAssessment else { return false }
            return JobMatchScoringService.isStale(
                assessment,
                application: application,
                currentResumeRevisionID: currentResumeRevisionID,
                preferences: preferences
            )
        }.count
    }

    func freshMatchScore(
        for application: JobApplication,
        currentResumeRevisionID: UUID?,
        preferences: JobMatchPreferences
    ) -> Int? {
        freshScore(for: application, currentResumeRevisionID: currentResumeRevisionID, preferences: preferences)
    }

    private func matches(
        _ filter: MatchScoreFilter,
        _ application: JobApplication,
        currentResumeRevisionID: UUID?,
        preferences: JobMatchPreferences
    ) -> Bool {
        switch filter {
        case .all:
            return true
        case .high:
            return freshScore(for: application, currentResumeRevisionID: currentResumeRevisionID, preferences: preferences).map { $0 >= 80 } ?? false
        case .medium:
            return freshScore(for: application, currentResumeRevisionID: currentResumeRevisionID, preferences: preferences).map { (60...79).contains($0) } ?? false
        case .low:
            return freshScore(for: application, currentResumeRevisionID: currentResumeRevisionID, preferences: preferences).map { $0 < 60 } ?? false
        case .unscored:
            return application.matchAssessment == nil
        case .stale:
            guard let assessment = application.matchAssessment else { return false }
            return JobMatchScoringService.isStale(
                assessment,
                application: application,
                currentResumeRevisionID: currentResumeRevisionID,
                preferences: preferences
            )
        }
    }

    private func freshScore(
        for application: JobApplication,
        currentResumeRevisionID: UUID?,
        preferences: JobMatchPreferences
    ) -> Int? {
        guard let assessment = application.matchAssessment,
              assessment.status == .ready,
              !JobMatchScoringService.isStale(
                assessment,
                application: application,
                currentResumeRevisionID: currentResumeRevisionID,
                preferences: preferences
              ) else {
            return nil
        }
        return assessment.overallScore
    }
}

/// Applications under one heading; without a title they are the whole list.
struct PipelineSection: Identifiable {
    let id: String
    var title: String?
    var detail = ""
    var stage: DesignSystem.Stage?
    let applications: [JobApplication]
}
