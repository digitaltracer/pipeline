import AppIntents
import Foundation
import SwiftData
import PipelineKit

/// An application as Siri, Spotlight and Shortcuts see it.
struct ApplicationEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Application"
    static let defaultQuery = ApplicationEntityQuery()

    let id: UUID

    @Property(title: "Company")
    var company: String

    @Property(title: "Role")
    var role: String

    @Property(title: "Status")
    var status: String

    init(id: UUID, company: String, role: String, status: String) {
        self.id = id
        self.company = company
        self.role = role
        self.status = status
    }

    init(_ application: JobApplication) {
        self.init(
            id: application.id,
            company: application.companyName,
            role: application.role,
            status: application.status.displayName
        )
    }

    /// Stands in for an application while app lock is on, so nothing about it shows outside Pipeline.
    static func hidden(id: UUID) -> ApplicationEntity {
        ApplicationEntity(id: id, company: "", role: "", status: "")
    }

    var displayRepresentation: DisplayRepresentation {
        guard !company.isEmpty else { return DisplayRepresentation(title: "An application") }
        let detail = [role, status].filter { !$0.isEmpty }.joined(separator: " · ")
        return DisplayRepresentation(title: "\(company)", subtitle: "\(detail)")
    }
}

/// Reads applications for Siri and Shortcuts. With app lock on it lists nothing.
struct ApplicationEntityQuery: EntityStringQuery {
    static let suggestionLimit = 20

    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [ApplicationEntity] {
        if PipelineIntentStore.hidesDetails { return identifiers.map(ApplicationEntity.hidden(id:)) }
        let wanted = Set(identifiers)
        return try PipelineIntentStore.applications()
            .filter { wanted.contains($0.id) }
            .map(ApplicationEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [ApplicationEntity] {
        guard !PipelineIntentStore.hidesDetails else { throw PipelineIntentError.locked }
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return try openRecent() }
        return try PipelineIntentStore.applications()
            .filter { $0.companyName.localizedStandardContains(query) || $0.role.localizedStandardContains(query) }
            .sorted(by: Self.recentFirst)
            .map(ApplicationEntity.init)
    }

    /// The most recently changed applications that are still open.
    @MainActor
    func suggestedEntities() async throws -> [ApplicationEntity] {
        try openRecent()
    }

    @MainActor
    private func openRecent() throws -> [ApplicationEntity] {
        guard !PipelineIntentStore.hidesDetails else { return [] }
        return try PipelineIntentStore.applications()
            .filter { $0.status != .archived && $0.status != .rejected }
            .sorted(by: Self.recentFirst)
            .prefix(Self.suggestionLimit)
            .map(ApplicationEntity.init)
    }

    private static func recentFirst(_ lhs: JobApplication, _ rhs: JobApplication) -> Bool {
        lhs.updatedAt > rhs.updatedAt
    }
}
