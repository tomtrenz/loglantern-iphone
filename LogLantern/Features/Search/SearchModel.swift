import Foundation
import Observation
import SwiftData

@Observable
final class SearchModel {
    var spl = "index=_internal | stats count by sourcetype"
    var timeRange: TimeRange = .last24Hours

    private(set) var isRunning = false
    private(set) var progress: Double = 0
    private(set) var result: SearchResult?
    private(set) var duration: Duration?
    var errorMessage: String?
    var showResults = false

    private var task: Task<Void, Never>?

    var canRun: Bool { !spl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isRunning }

    func load(spl: String, timeRange: TimeRange) {
        cancel()
        self.spl = spl
        self.timeRange = timeRange
        errorMessage = nil
    }

    func run(client: SplunkClient, history: ModelContext, session: SessionStore) {
        task?.cancel()
        let spl = spl
        let timeRange = timeRange
        isRunning = true
        progress = 0
        errorMessage = nil

        task = Task {
            defer { isRunning = false }
            let start = ContinuousClock.now
            do {
                let result = try await client.search(spl, timeRange: timeRange) { value in
                    self.progress = value
                }
                let elapsed = ContinuousClock.now - start
                self.result = result
                self.duration = elapsed
                self.showResults = true
                history.insert(QueryHistoryEntry(
                    spl: spl, timeRange: timeRange, resultCount: result.rows.count,
                    durationSeconds: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18))
            } catch is CancellationError {
                // user cancelled
            } catch let error as URLError where error.code == .cancelled {
                // user cancelled
            } catch SplunkError.unauthorized {
                session.signOut(notice: String(localized: "Your Splunk session is no longer valid. Please sign in again."))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        isRunning = false
    }
}
