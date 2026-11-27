import Foundation
import SwiftData

@Model
final class SavedQuery {
    var name: String
    var spl: String
    var timeRangeRaw: String
    var createdAt: Date

    init(name: String, spl: String, timeRange: TimeRange, createdAt: Date = .now) {
        self.name = name
        self.spl = spl
        self.timeRangeRaw = timeRange.rawValue
        self.createdAt = createdAt
    }

    var timeRange: TimeRange { TimeRange(rawValue: timeRangeRaw) ?? .last24Hours }
}

@Model
final class QueryHistoryEntry {
    var spl: String
    var timeRangeRaw: String
    var executedAt: Date
    var resultCount: Int
    var durationSeconds: Double

    init(spl: String, timeRange: TimeRange, resultCount: Int, durationSeconds: Double, executedAt: Date = .now) {
        self.spl = spl
        self.timeRangeRaw = timeRange.rawValue
        self.resultCount = resultCount
        self.durationSeconds = durationSeconds
        self.executedAt = executedAt
    }

    var timeRange: TimeRange { TimeRange(rawValue: timeRangeRaw) ?? .last24Hours }
}

enum StarterQueries {
    /// Queries that work on any Splunk instance (they only use the `_internal` index).
    static func insert(into context: ModelContext) {
        let queries = [
            SavedQuery(
                name: String(localized: "Internal events by sourcetype"),
                spl: "index=_internal | stats count by sourcetype",
                timeRange: .last24Hours),
            SavedQuery(
                name: String(localized: "Errors by component"),
                spl: "index=_internal log_level=ERROR | stats count by component",
                timeRange: .last24Hours),
            SavedQuery(
                name: String(localized: "Events over time"),
                spl: "index=_internal | timechart span=1h limit=5 count by sourcetype",
                timeRange: .last24Hours),
            SavedQuery(
                name: String(localized: "Latest events"),
                spl: "index=_internal | head 50 | table _time host sourcetype _raw",
                timeRange: .last15Minutes),
        ]
        queries.forEach(context.insert)
    }
}
