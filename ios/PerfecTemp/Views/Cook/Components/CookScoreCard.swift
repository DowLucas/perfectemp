import SwiftUI
import PerfecTempEngine

/// Precision ring + grade for a cook. The number is not arbitrary points:
/// it is 100 minus 10 per °C that the peak core temperature missed target.
struct CookScoreCard: View {
    let score: CookScore
    /// Animate the ring filling from zero when the card appears.
    var animated: Bool = true

    @State private var shownFraction: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fraction: Double { Double(score.precision) / 100 }

    var body: some View {
        HStack(spacing: 18) {
            ring
            VStack(alignment: .leading, spacing: 6) {
                Label(score.grade.title, systemImage: score.grade.symbol)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(score.grade.color)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .card(tint: score.grade.color)
        .onAppear {
            guard animated, !reduceMotion else { shownFraction = fraction; return }
            withAnimation(.spring(response: 1.1, dampingFraction: 0.75).delay(0.25)) {
                shownFraction = fraction
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(score.grade.title). Precision \(score.precision) out of 100. \(detail)")
    }

    private var ring: some View {
        ZStack {
            Circle().stroke(Theme.surfaceHi, lineWidth: 9)
            Circle()
                .trim(from: 0, to: shownFraction)
                .stroke(score.grade.color.gradient, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -2) {
                Text("\(Int((shownFraction * 100).rounded()))")
                    .font(Theme.numeric(26))
                    .contentTransition(.numericText())
                Text("precision")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 84, height: 84)
    }

    private var detail: String {
        let peak = String(format: "%.1f°C", score.peakC)
        let target = String(format: "%.0f°C", score.targetC)
        return "Peaked at \(peak), \(Format.deviation(score.deviationC)) from the \(target) target."
    }
}
