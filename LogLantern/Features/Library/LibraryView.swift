import AppIntents
import SwiftData
import SwiftUI

/// Saved queries and search history (SwiftData).
struct LibraryView: View {
    var onSelect: (String, TimeRange) -> Void

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SavedQuery.createdAt) private var saved: [SavedQuery]
    @Query(sort: \QueryHistoryEntry.executedAt, order: .reverse) private var history: [QueryHistoryEntry]

    var body: some View {
        NavigationStack {
            List {
                Section("Saved queries") {
                    if saved.isEmpty {
                        Text("Save a query with the star button on the Search tab.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(saved) { query in
                        Button {
                            onSelect(query.spl, query.timeRange)
                        } label: {
                            QueryRow(title: query.name, spl: query.spl, detail: Text(query.timeRange.label))
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { saved[$0] }.forEach(modelContext.delete)
                        try? modelContext.save()
                        LogLanternShortcuts.updateAppShortcutParameters()
                    }
                }

                Section("History") {
                    if history.isEmpty {
                        Text("Searches you run will appear here.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(history.prefix(100)) { entry in
                        Button {
                            onSelect(entry.spl, entry.timeRange)
                        } label: {
                            QueryRow(
                                title: nil, spl: entry.spl,
                                detail: Text("\(entry.executedAt, format: .relative(presentation: .named)) · \(entry.resultCount) results"))
                        }
                    }
                    .onDelete { offsets in
                        let visible = Array(history.prefix(100))
                        offsets.map { visible[$0] }.forEach(modelContext.delete)
                    }
                }
            }
            .appBackground()
            .navigationTitle("Library")
            .toolbar {
                EditButton()
            }
        }
    }
}

private struct QueryRow: View {
    let title: String?
    let spl: String
    let detail: Text

    var body: some View {
        // Rows are buttons, so .secondary would derive from the green tint and become unreadable.
        // Concrete colors keep the small text high-contrast in both light and dark mode.
        VStack(alignment: .leading, spacing: 4) {
            if let title {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.tint)
            }
            Text(spl)
                .font(.footnote.monospaced())
                .foregroundStyle(Color.primary)
                .lineLimit(2)
            detail
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
        }
    }
}
