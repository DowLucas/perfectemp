import SwiftUI
import PerfecTempEngine

struct TempGaugeView: View {
    let frame: CookFrame?

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(displayTemp)
                    .font(.system(size: 88, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tempColor)
                    .contentTransition(.numericText(countsDown: false))
                    .animation(.easeInOut(duration: 0.3), value: displayTemp)
                Text("°C")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(.secondary)
            }

            if let frame {
                rateBadge(rate: frame.rateCPerMin)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: -

    private var displayTemp: String {
        guard let frame else { return "--.-" }
        return String(format: "%.1f", frame.filteredC)
    }

    private var tempColor: Color {
        guard let frame else { return .secondary }
        let t = frame.filteredC
        if t < 30  { return .blue }
        if t < 60  { return .orange }
        return .red
    }

    private func rateBadge(rate: Double) -> some View {
        let (icon, color, text) = rateInfo(rate: rate)
        return Label {
            Text(text)
                .monospacedDigit()
        } icon: {
            Image(systemName: icon)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(color.opacity(0.12), in: Capsule())
    }

    private func rateInfo(rate: Double) -> (icon: String, color: Color, text: String) {
        if rate > 0.1 {
            return ("arrow.up", .orange, String(format: "+%.1f °C/min", rate))
        } else if rate < -0.1 {
            return ("arrow.down", .blue, String(format: "%.1f °C/min", rate))
        } else {
            return ("arrow.right", .secondary, String(format: "%.1f °C/min", rate))
        }
    }
}
