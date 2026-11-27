import Foundation

nonisolated struct ChartSlice: Identifiable, Hashable, Sendable {
    var id: String { label }
    let label: String
    let value: Double
}

nonisolated struct ChartPoint: Identifiable, Hashable, Sendable {
    var id: String { "\(series)|\(date.timeIntervalSince1970)" }
    let date: Date
    let series: String
    let value: Double
}

/// Turns tabular Splunk results into chart data.
/// `stats ... by x` → pie slices, `timechart ...` → time series.
nonisolated enum ChartData {
    static let maxSlices = 8

    static func isChartable(_ result: SearchResult) -> Bool {
        timeSeries(from: result) != nil || slices(from: result) != nil
    }

    /// Fields whose present values are all numeric (ignores internal `_xxx` fields).
    static func numericFields(in result: SearchResult) -> [String] {
        guard !result.rows.isEmpty else { return [] }
        return result.fields.filter { field in
            guard !field.hasPrefix("_") else { return false }
            let values = result.rows.compactMap { $0.values[field] }.filter { !$0.isEmpty }
            return !values.isEmpty && values.allSatisfy { Double($0) != nil }
        }
    }

    static func slices(from result: SearchResult) -> [ChartSlice]? {
        let numeric = numericFields(in: result)
        guard let valueField = numeric.contains("count") ? "count" : numeric.first else { return nil }
        let labelFields = result.fields.filter { !$0.hasPrefix("_") && !numeric.contains($0) }
        guard !labelFields.isEmpty else { return nil }

        var totals: [String: Double] = [:]
        for row in result.rows {
            guard let value = row.values[valueField].flatMap(Double.init), value > 0 else { continue }
            let label = labelFields.map { row.values[$0] ?? "" }.joined(separator: " · ")
            totals[label, default: 0] += value
        }
        guard !totals.isEmpty else { return nil }

        let unsorted: [ChartSlice] = totals.map { key, value in
            ChartSlice(label: key.isEmpty ? "—" : key, value: value)
        }
        let sorted = unsorted.sorted { (a: ChartSlice, b: ChartSlice) -> Bool in
            a.value == b.value ? a.label < b.label : a.value > b.value
        }
        guard sorted.count > maxSlices else { return sorted }
        let rest: Double = sorted.dropFirst(maxSlices - 1).map(\.value).reduce(0, +)
        return Array(sorted.prefix(maxSlices - 1)) + [ChartSlice(label: String(localized: "Other"), value: rest)]
    }

    static func timeSeries(from result: SearchResult) -> [ChartPoint]? {
        guard result.fields.contains("_time") else { return nil }
        let numeric = numericFields(in: result)
        guard !numeric.isEmpty else { return nil }

        var points: [ChartPoint] = []
        for row in result.rows {
            guard let date = row.values["_time"].flatMap(parseDate) else { continue }
            for field in numeric {
                if let value = row.values[field].flatMap(Double.init) {
                    points.append(ChartPoint(date: date, series: field, value: value))
                }
            }
        }
        return points.isEmpty ? nil : points
    }

    /// Splunk `_time` looks like `2026-11-27T12:00:00.000+01:00`.
    static func parseDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        return Double(text).map(Date.init(timeIntervalSince1970:))
    }
}
