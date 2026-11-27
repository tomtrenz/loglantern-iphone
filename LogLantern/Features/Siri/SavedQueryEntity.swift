import AppIntents
import Foundation
import SwiftData

/// A saved query as Siri and Shortcuts see it. Built from the SwiftData `SavedQuery`.
nonisolated struct SavedQueryEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Saved query"
    static let defaultQuery = SavedQueryEntityQuery()

    /// Stable id: the SwiftData persistent identifier, encoded as text.
    let id: String
    let name: String
    let spl: String
    let timeRange: TimeRange

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(spl)")
    }
}

extension SavedQueryEntity {
    init(_ query: SavedQuery) {
        // Sorted keys: JSON key order is otherwise random, and the id must be identical every time.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let encoded = try? encoder.encode(query.persistentModelID)
        self.init(
            id: encoded?.base64EncodedString() ?? query.name,
            name: query.name,
            spl: query.spl,
            timeRange: query.timeRange)
    }
}

/// Tells Siri/Shortcuts which saved queries exist and finds them by id or by spoken name.
nonisolated struct SavedQueryEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [SavedQueryEntity] {
        try allQueries().filter { identifiers.contains($0.id) }
    }

    @MainActor
    func suggestedEntities() async throws -> [SavedQueryEntity] {
        try allQueries()
    }

    @MainActor
    func entities(matching string: String) async throws -> [SavedQueryEntity] {
        try allQueries().filter { $0.name.localizedStandardContains(string) }
    }

    @MainActor
    private func allQueries() throws -> [SavedQueryEntity] {
        let context = AppModelContainer.shared.mainContext
        let descriptor = FetchDescriptor<SavedQuery>(sortBy: [SortDescriptor(\.createdAt)])
        return try context.fetch(descriptor).map(SavedQueryEntity.init)
    }
}
