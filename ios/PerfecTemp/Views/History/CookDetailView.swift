import SwiftUI
import SwiftData
import Charts

struct CookDetailView: View {

    private let recordID: UUID

    @Query private var matches: [CookRecord]

    init(recordID: UUID) {
        self.recordID = recordID
        _matches = Query(filter: #Predicate<CookRecord> { $0.id == recordID })
    }

    var body: some View {
        Group {
            if let record = matches.first {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        summarySection(record)
                        chartSection(record)
                    }
                    .padding()
                }
                .navigationTitle(record.profileLabel)
                .navigationBarTitleDisplayMode(.large)
            } else {
                ContentUnavailableView("Record not found", systemImage: "questionmark.circle")
            }
        }
    }

    // MARK: Summary

    @ViewBuilder
    private func summarySection(_ record: CookRecord) -> some View {
        GroupBox("Summary") {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                summaryRow("Profile", record.profileLabel)
                summaryRow("Doneness", record.donenessLabel)
                summaryRow("Method", record.cookMethod.replacingOccurrences(of: "_", with: " ").capitalized)
                summaryRow("Final state", record.finalState.replacingOccurrences(of: "_", with: " ").capitalized)
                if let temp = record.finalTempC {
                    summaryRow("Final temp", String(format: "%.1f °C", temp))
                }
                if let duration = record.duration {
                    summaryRow("Duration", formattedDuration(duration))
                }
                summaryRow("Started", record.startedAt.formatted(date: .abbreviated, time: .shortened))
            }
        }
    }

    private func summaryRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.leading)
            Text(value)
                .fontWeight(.medium)
                .gridColumnAlignment(.leading)
        }
    }

    // MARK: Chart

    @ViewBuilder
    private func chartSection(_ record: CookRecord) -> some View {
        let samples = record.samples
        if samples.isEmpty {
            EmptyView()
        } else {
            GroupBox("Temperature") {
                Chart {
                    ForEach(samples, id: \.ts) { sample in
                        LineMark(
                            x: .value("Time", sample.ts),
                            y: .value("Temp (°C)", sample.tempC)
                        )
                        .foregroundStyle(Color.accentColor)
                        .interpolationMethod(.catmullRom)
                    }
                    if let finalTemp = record.finalTempC {
                        RuleMark(y: .value("Final", finalTemp))
                            .foregroundStyle(.orange)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                            .annotation(position: .trailing, alignment: .leading) {
                                Text(String(format: "%.0f°", finalTemp))
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel(format: .dateTime.hour().minute())
                    }
                }
                .chartYAxisLabel("°C")
                .frame(height: 220)
            }
        }
    }

    // MARK: Helpers

    private func formattedDuration(_ seconds: TimeInterval) -> String {
        let mins = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return mins > 0 ? "\(mins) min \(secs) sec" : "\(secs) sec"
    }
}
