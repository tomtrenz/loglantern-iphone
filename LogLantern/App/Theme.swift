import SwiftUI

/// Splunk-classic green palette. Every color has a light and a dark variant in Assets.xcassets.
enum Theme {
    /// Chart series colors, alternating dark/light greens so neighbouring slices stay distinguishable.
    static let chartPalette: [Color] = [.chart1, .chart2, .chart3, .chart4, .chart5, .chart6, .chart7, .chart8]
}

extension View {
    /// Light green-grey (light mode) or near-black green (dark mode) behind forms and lists.
    func appBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(Color.appBackground)
    }
}
