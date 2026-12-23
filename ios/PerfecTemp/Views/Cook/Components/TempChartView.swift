import Charts
import SwiftUI
import PerfecTempEngine

/// Core-temperature curve with the pull and target lines. Used live on the
/// cook screen and for finished cooks in history.
struct TempChartView: View {
    let readings: [TemperatureSample]
    let pullC: Double?
    let targetC: Double?
    var height: CGFloat = 190

    private static let maxPoints = 300
    /// Padding (°C) above/below the data so the curve never touches the frame.
    private static let domainPaddingC = 3.0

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

    private func domain(for samples: [TemperatureSample]) -> ClosedRange<Double> {
        let temps = samples.map(\.tempC) + [pullC, targetC].compactMap { $0 }
        let lo = (temps.min() ?? 0) - Self.domainPaddingC
        let hi = (temps.max() ?? 100) + Self.domainPaddingC
        return lo...max(hi, lo + 1)
    }

    var body: some View {
        let samples = downsampled

        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: "Temperature curve", symbol: "waveform.path.ecg", tint: Theme.ember)

            if samples.count < 2 {
                VStack(spacing: 8) {
                    Image(systemName: "waveform.path")
                        .font(.title2)
                        .symbolEffect(.variableColor.iterative, options: .repeating)
                    Text("Collecting readings…")
                        .font(.footnote)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .frame(height: height)
            } else {
                chart(samples)
            }
        }
        .card()
    }

    private func chart(_ samples: [TemperatureSample]) -> some View {
        let yDomain = domain(for: samples)

        return Chart {
            ForEach(samples, id: \.ts) { sample in
                AreaMark(
                    x: .value("Time", sample.ts),
                    yStart: .value("Base", yDomain.lowerBound),
                    yEnd: .value("°C", sample.tempC)
                )
                .foregroundStyle(
                    LinearGradient(colors: [Theme.ember.opacity(0.35), Theme.ember.opacity(0.02)],
                                   startPoint: .top, endPoint: .bottom)
                )
                .interpolationMethod(.monotone)

                LineMark(
                    x: .value("Time", sample.ts),
                    y: .value("°C", sample.tempC)
                )
                .foregroundStyle(
                    LinearGradient(colors: [Theme.amber, Theme.ember], startPoint: .leading, endPoint: .trailing)
                )
                .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.monotone)
            }

            if let last = samples.last {
                PointMark(x: .value("Time", last.ts), y: .value("°C", last.tempC))
                    .foregroundStyle(Theme.ember)
                    .symbolSize(70)
            }

            if let pull = pullC {
                rule(at: pull, label: "Pull", color: Theme.coal)
            }
            // Skip the target line when it coincides with pull (hold-at-target cooks).
            if let target = targetC, abs(target - (pullC ?? -.infinity)) > 0.05 {
                rule(at: target, label: "Target", color: Theme.done)
            }
        }
        .chartYScale(domain: yDomain)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Theme.hairline)
                AxisValueLabel(format: .dateTime.hour().minute())
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Theme.hairline)
                AxisValueLabel {
                    if let d = value.as(Double.self) {
                        Text("\(Int(d))°")
                    }
                }
            }
        }
        .frame(height: height)
    }

    private func rule(at tempC: Double, label: String, color: Color) -> some ChartContent {
        RuleMark(y: .value(label, tempC))
            .foregroundStyle(color.opacity(0.8))
            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .annotation(position: .top, alignment: .trailing, spacing: 2) {
                Text("\(label) \(Format.temp(tempC, decimals: tempC.rounded() == tempC ? 0 : 1))")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(color)
            }
    }
}
