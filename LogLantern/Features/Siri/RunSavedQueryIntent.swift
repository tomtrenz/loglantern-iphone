import AppIntents
import SwiftData
import SwiftUI

/// "Hey Siri, run Errors by component in LogLantern" → runs the saved query and speaks the result.
struct RunSavedQueryIntent: AppIntent {
    static let title: LocalizedStringResource = "Run saved query"
    static let description = IntentDescription("Runs a saved Splunk query and tells you the result.")

    @Parameter(title: "Query", requestValueDialog: "Which saved query?")
    var query: SavedQueryEntity

    init() {}

    init(query: SavedQueryEntity) {
        self.query = query
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        guard let client = SessionStore.storedClient() else {
            throw LogLanternIntentError.notSignedIn
        }

        let start = ContinuousClock.now
        let result: SearchResult
        do {
            // Siri does not wait forever; long searches belong in the app.
            result = try await client.search(query.spl, timeRange: query.timeRange, timeout: .seconds(25)) { _ in }
        } catch SplunkError.unauthorized {
            throw LogLanternIntentError.notSignedIn
        }
        let elapsed = ContinuousClock.now - start

        let context = AppModelContainer.shared.mainContext
        context.insert(QueryHistoryEntry(
            spl: query.spl, timeRange: query.timeRange, resultCount: result.rows.count,
            durationSeconds: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18))
        try? context.save()

        let spoken = ResultSummary.spoken(name: query.name, result: result)
        return .result(
            dialog: IntentDialog(stringLiteral: spoken),
            view: ResultSnippetView(name: query.name, result: result))
    }
}

nonisolated enum LogLanternIntentError: Error, CustomLocalizedStringResourceConvertible {
    case notSignedIn

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notSignedIn: "Open LogLantern and sign in to Splunk first."
        }
    }
}

/// Small card Siri shows under its answer.
struct ResultSnippetView: View {
    let name: String
    let result: SearchResult

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name)
                .font(.headline)
            Text("\(result.rows.count) results")
                .font(.subheadline)
                .foregroundStyle(Color.secondaryText)
            if let slices = ChartData.slices(from: result) {
                ForEach(Array(slices.prefix(5).enumerated()), id: \.element.id) { index, slice in
                    HStack {
                        Circle()
                            .fill(Theme.chartPalette[index % Theme.chartPalette.count])
                            .frame(width: 10, height: 10)
                        Text(slice.label)
                            .lineLimit(1)
                        Spacer()
                        Text(slice.value, format: .number)
                            .monospacedDigit()
                    }
                    .font(.callout)
                }
            }
        }
        .padding()
    }
}
