import Foundation

// MARK: - Raw Splunk REST responses (output_mode=json)

nonisolated struct SplunkMessage: Decodable, Sendable, Hashable {
    let type: String?
    let text: String?
}

nonisolated struct SplunkMessagesResponse: Decodable, Sendable {
    let messages: [SplunkMessage]?
}

nonisolated struct SplunkEntry<Content: Decodable & Sendable>: Decodable, Sendable {
    let name: String?
    let content: Content?
}

nonisolated struct SplunkFeed<Content: Decodable & Sendable>: Decodable, Sendable {
    let entry: [SplunkEntry<Content>]
}

nonisolated struct SplunkTokenContent: Decodable, Sendable {
    let id: String?
    let token: String?
}

nonisolated struct SplunkCurrentContext: Decodable, Sendable {
    let username: String?
}

nonisolated struct SplunkJobCreated: Decodable, Sendable {
    let sid: String
}

nonisolated struct SplunkJobStatus: Decodable, Sendable {
    let isDone: Bool
    let isFailed: Bool
    let dispatchState: String?
    let doneProgress: Double
    let resultCount: Int
    let messages: [SplunkMessage]

    private enum CodingKeys: String, CodingKey {
        case isDone, isFailed, dispatchState, doneProgress, resultCount, messages
    }

    init(isDone: Bool, isFailed: Bool, dispatchState: String?, doneProgress: Double, resultCount: Int, messages: [SplunkMessage] = []) {
        self.isDone = isDone
        self.isFailed = isFailed
        self.dispatchState = dispatchState
        self.doneProgress = doneProgress
        self.resultCount = resultCount
        self.messages = messages
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isDone = c.flexibleBool(.isDone)
        isFailed = c.flexibleBool(.isFailed)
        dispatchState = try? c.decodeIfPresent(String.self, forKey: .dispatchState)
        doneProgress = (try? c.decodeIfPresent(Double.self, forKey: .doneProgress)) ?? 0
        resultCount = (try? c.decodeIfPresent(Int.self, forKey: .resultCount)) ?? 0
        messages = (try? c.decodeIfPresent([SplunkMessage].self, forKey: .messages)) ?? []
    }
}

/// A single result value: Splunk returns multivalue fields as arrays.
nonisolated enum FieldValue: Decodable, Sendable, Hashable {
    case single(String)
    case multi([String])

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) {
            self = .single(s)
        } else if let a = try? c.decode([String].self) {
            self = .multi(a)
        } else if let d = try? c.decode(Double.self) {
            self = .single(d.formatted(.number.grouping(.never)))
        } else if let b = try? c.decode(Bool.self) {
            self = .single(String(b))
        } else {
            self = .single("")
        }
    }

    var display: String {
        switch self {
        case .single(let s): s
        case .multi(let a): a.joined(separator: ", ")
        }
    }
}

nonisolated struct SplunkResultsResponse: Decodable, Sendable {
    let fields: [String]
    let results: [[String: FieldValue]]
    let messages: [SplunkMessage]

    private enum CodingKeys: String, CodingKey { case fields, results, messages }

    private struct FieldName: Decodable {
        let name: String
        init(from decoder: any Decoder) throws {
            if let s = try? decoder.singleValueContainer().decode(String.self) {
                name = s
            } else {
                struct Object: Decodable { let name: String }
                name = try Object(from: decoder).name
            }
        }
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fields = ((try? c.decodeIfPresent([FieldName].self, forKey: .fields)) ?? []).map(\.name)
        results = try c.decodeIfPresent([[String: FieldValue]].self, forKey: .results) ?? []
        messages = (try? c.decodeIfPresent([SplunkMessage].self, forKey: .messages)) ?? []
    }
}

private extension KeyedDecodingContainer {
    nonisolated func flexibleBool(_ key: Key) -> Bool {
        if let b = try? decodeIfPresent(Bool.self, forKey: key) { return b }
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return i != 0 }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s == "1" || s.lowercased() == "true" }
        return false
    }
}

// MARK: - Domain

nonisolated struct ResultRow: Identifiable, Hashable, Sendable {
    let id: Int
    let values: [String: String]
}

nonisolated struct SearchResult: Hashable, Sendable {
    /// Every field Splunk returned, in Splunk's order.
    let allFields: [String]
    /// Fields worth showing in the table: no internal `_xxx` fields except `_time` (first) and `_raw` (last).
    let fields: [String]
    let rows: [ResultRow]
    let messages: [SplunkMessage]

    init(response: SplunkResultsResponse) {
        var all = response.fields
        if all.isEmpty, let first = response.results.first {
            all = first.keys.sorted()
        }
        allFields = all

        var visible = all.filter { !$0.hasPrefix("_") }
        if all.contains("_time") { visible.insert("_time", at: 0) }
        if all.contains("_raw") { visible.append("_raw") }
        fields = visible.isEmpty ? all : visible

        rows = response.results.enumerated().map { index, row in
            ResultRow(id: index, values: row.mapValues(\.display))
        }
        messages = response.messages
    }
}

nonisolated enum TimeRange: String, CaseIterable, Identifiable, Codable, Sendable {
    case last15Minutes, lastHour, last24Hours, last7Days, allTime

    var id: String { rawValue }

    var earliest: String? {
        switch self {
        case .last15Minutes: "-15m"
        case .lastHour: "-1h"
        case .last24Hours: "-24h"
        case .last7Days: "-7d"
        case .allTime: nil
        }
    }

    var label: LocalizedStringResource {
        switch self {
        case .last15Minutes: "Last 15 minutes"
        case .lastHour: "Last hour"
        case .last24Hours: "Last 24 hours"
        case .last7Days: "Last 7 days"
        case .allTime: "All time"
        }
    }
}
