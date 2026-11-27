import Charts
import SwiftUI

struct ResultsChartView: View {
    let result: SearchResult

    var body: some View {
        if let points = ChartData.timeSeries(from: result) {
            TimeSeriesChart(points: points)
        } else if let slices = ChartData.slices(from: result) {
            DonutChart(slices: slices)
        } else {
            ContentUnavailableView(
                "Nothing to chart", systemImage: "chart.pie",
                description: Text("Use stats or timechart, for example: stats count by sourcetype"))
        }
    }
}

private struct DonutChart: View {
    let slices: [ChartSlice]
    @State private var selectedAngle: Double?

    private var total: Double { slices.reduce(0) { $0 + $1.value } }

    private var selected: ChartSlice? {
        guard let selectedAngle else { return nil }
        var cumulative = 0.0
        for slice in slices {
            cumulative += slice.value
            if selectedAngle <= cumulative { return slice }
        }
        return nil
    }

    var body: some View {
        List {
            Section {
                Chart(slices) { slice in
                    SectorMark(
                        angle: .value("Value", slice.value),
                        innerRadius: .ratio(0.6),
                        angularInset: 1.5
                    )
                    .cornerRadius(4)
                    .foregroundStyle(by: .value("Label", slice.label))
                    .opacity(selected == nil || selected == slice ? 1 : 0.35)
                }
                .chartForegroundStyleScale(domain: slices.map(\.label), range: Theme.chartPalette)
                .chartAngleSelection(value: $selectedAngle)
                .chartLegend(.hidden)
                .chartBackground { proxy in
                    GeometryReader { geometry in
                        if let anchor = proxy.plotFrame {
                            let frame = geometry[anchor]
                            VStack(spacing: 2) {
                                if let selected {
                                    Text(selected.label)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Text(selected.value, format: .number)
                                        .font(.title2.bold())
                                } else {
                                    Text("Total")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(total, format: .number)
                                        .font(.title2.bold())
                                }
                            }
                            .frame(maxWidth: frame.width * 0.5)
                            .position(x: frame.midX, y: frame.midY)
                        }
                    }
                }
                .frame(height: 280)
                .padding(.vertical)
            }

            Section {
                ForEach(Array(slices.enumerated()), id: \.element.id) { index, slice in
                    LabeledContent {
                        Text("\(slice.value, format: .number) · \(slice.value / total, format: .percent.precision(.fractionLength(1)))")
                            .monospacedDigit()
                    } label: {
                        Label {
                            Text(slice.label)
                                .lineLimit(2)
                        } icon: {
                            Circle()
                                .fill(Theme.chartPalette[index % Theme.chartPalette.count])
                                .frame(width: 12, height: 12)
                        }
                    }
                }
            }
        }
        .appBackground()
    }
}

private struct TimeSeriesChart: View {
    let points: [ChartPoint]

    var body: some View {
        List {
            Section {
                Chart(points) { point in
                    LineMark(
                        x: .value("Time", point.date),
                        y: .value("Value", point.value)
                    )
                    .foregroundStyle(by: .value("Series", point.series))
                    .interpolationMethod(.monotone)
                }
                .chartForegroundStyleScale(range: Theme.chartPalette)
                .chartLegend(position: .bottom, alignment: .leading)
                .frame(height: 300)
                .padding(.vertical)
            }
        }
        .appBackground()
    }
}
