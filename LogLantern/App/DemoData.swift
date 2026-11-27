#if DEBUG
import Foundation
import SwiftUI

/// Sample results for SwiftUI previews and for checking the UI without a Splunk server.
/// Launch with `-demo-results` to open straight into a results screen (debug builds only).
enum DemoData {
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("-demo-results") }

    static let stats: SearchResult = make(
        fields: ["sourcetype", "count"],
        rows: [
            ("splunkd", 48210), ("splunkd_access", 12877), ("splunk_web_access", 6120),
            ("scheduler", 3311), ("splunkd_ui_access", 2470), ("mongod", 1288),
            ("splunk_python", 940), ("kvstore", 512), ("audittrail", 233), ("metrics", 120),
        ].map { ["sourcetype": $0.0, "count": String($0.1)] })

    private static func make(fields: [String], rows: [[String: String]]) -> SearchResult {
        let json = try! JSONSerialization.data(withJSONObject: [
            "fields": fields.map { ["name": $0] },
            "results": rows,
        ])
        return SearchResult(response: try! JSONDecoder().decode(SplunkResultsResponse.self, from: json))
    }
}

struct DemoRootView: View {
    var body: some View {
        NavigationStack {
            ResultsView(result: DemoData.stats)
        }
    }
}

#Preview("Results – stats") {
    DemoRootView()
}
#endif
