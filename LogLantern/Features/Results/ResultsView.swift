import SwiftUI

struct ResultsView: View {
    let result: SearchResult

    private enum Mode: Hashable { case table, chart }

    @State private var mode: Mode
    @State private var selectedRow: ResultRow?

    init(result: SearchResult) {
        self.result = result
        _mode = State(initialValue: ChartData.isChartable(result) ? .chart : .table)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $mode) {
                Label("Table", systemImage: "tablecells").tag(Mode.table)
                Label("Chart", systemImage: "chart.pie").tag(Mode.chart)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            ForEach(result.messages.filter { $0.type == "WARN" || $0.type == "ERROR" }, id: \.self) { message in
                Label {
                    Text(message.text ?? "")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.tint)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
            }

            switch mode {
            case .table:
                ResultsTableView(result: result) { selectedRow = $0 }
            case .chart:
                ResultsChartView(result: result)
            }
        }
        .background(Color.appBackground)
        .navigationTitle(Text("\(result.rows.count) results"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selectedRow) { row in
            EventDetailView(row: row, fields: result.allFields)
        }
    }
}

struct ResultsTableView: View {
    let result: SearchResult
    var onSelect: (ResultRow) -> Void

    var body: some View {
        if result.rows.isEmpty {
            ContentUnavailableView(
                "No results", systemImage: "tray",
                description: Text("The search finished without any results."))
        } else {
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(result.rows) { row in
                            HStack(alignment: .top, spacing: 0) {
                                ForEach(result.fields, id: \.self) { field in
                                    Text(row.values[field] ?? "")
                                        .font(.caption.monospaced())
                                        .lineLimit(4)
                                        .frame(width: width(for: field), alignment: .leading)
                                        .padding(6)
                                }
                            }
                            .background(row.id.isMultiple(of: 2) ? Color(.systemBackground) : Color.tableStripe)
                            .contentShape(.rect)
                            .onTapGesture { onSelect(row) }
                        }
                    } header: {
                        HStack(spacing: 0) {
                            ForEach(result.fields, id: \.self) { field in
                                Text(field)
                                    .font(.caption.bold())
                                    .lineLimit(1)
                                    .frame(width: width(for: field), alignment: .leading)
                                    .padding(6)
                            }
                        }
                        .background(Color.tableHeader)
                    }
                }
            }
        }
    }

    private func width(for field: String) -> CGFloat {
        switch field {
        case "_raw": 420
        case "_time": 190
        default: 140
        }
    }
}

struct EventDetailView: View {
    let row: ResultRow
    let fields: [String]
    @Environment(\.dismiss) private var dismiss

    private var presentFields: [String] { fields.filter { row.values[$0] != nil } }

    private var shareText: String {
        presentFields.map { "\($0)=\(row.values[$0] ?? "")" }.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            List(presentFields, id: \.self) { field in
                VStack(alignment: .leading, spacing: 4) {
                    Text(field)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(row.values[field] ?? "")
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                }
            }
            .appBackground()
            .navigationTitle("Event")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: shareText)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
