import Foundation

/// Short, speakable summary of a search result (used by Siri).
nonisolated enum ResultSummary {
    static let spokenTopCount = 3

    static func spoken(name: String, result: SearchResult) -> String {
        let count = result.rows.count
        var text = String(localized: "\(name): \(count) results.")
        if let slices = ChartData.slices(from: result), !slices.isEmpty {
            let top = slices.prefix(spokenTopCount)
                .map { "\($0.label) \($0.value.formatted(.number))" }
                .formatted(.list(type: .and))
            text += " " + String(localized: "Top: \(top).")
        }
        return text
    }
}
