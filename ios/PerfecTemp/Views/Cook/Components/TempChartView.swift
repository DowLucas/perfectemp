import Charts
import SwiftUI
import PerfecTempEngine

struct TempChartView: View {
    let readings: [TemperatureSample]
    let pullC: Double?
    let targetC: Double?

    private static let maxPoints = 300

    private var downsampled: [TemperatureSample] {
        guard readings.count > Self.maxPoints else { return readings }
        let step = readings.count / Self.maxPoints
        var result = stride(from: 0, to: readings.count, by: max(1, step)).map { readings[$0] }
        // Always include the latest reading
        if result.last?.ts != readings.last?.ts, let last = readings.last {
            result.append(last)
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Temperature")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            if downsampled.count < 2 {
                Color.clear
                    .frame(height: 180)
                    .overlay {
                        Text("Waiting for data…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
            } else {
                Chart {
                    ForEach(downsampled, id: \.ts) { sample in
                        LineMark(
                            x: .value("Time", sample.ts),
                            y: .value("°C", sample.tempC)
                        )
                        .foregroundStyle(.orange)
                        .interpolationMethod(.catmullRom)
                    }

                    if let pull = pullC {
                        RuleMark(y: .value("Pull", pull))
                            .foregroundStyle(.red.opacity(0.7))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .annotation(position: .trailing) {
                                Text("Pull")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.red)
                            }
                    }

                    if let target = targetC {
                        RuleMark(y: .value("Target", target))
                            .foregroundStyle(.green.opacity(0.7))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .annotation(position: .trailing) {
                                Text("Target")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.green)
                            }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .minute, count: 5)) { _ in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel(format: .dateTime.minute().second())
                    }
                }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let d = value.as(Double.self) {
                                Text("\(Int(d))°")
                            }
                        }
                    }
                }
                .frame(height: 180)
            }
        }
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
