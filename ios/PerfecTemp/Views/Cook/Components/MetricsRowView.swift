import SwiftUI
import PerfecTempEngine

struct MetricsRowView: View {
    let frame: CookFrame?

    var body: some View {
        HStack(spacing: 10) {
            StatCard(
                label: "Target",
                value: frame.map { String(format: "%.0f°C", $0.targetCoreC) } ?? "--",
                systemImage: "target"
            )
            StatCard(
                label: "Pull At",
                value: frame.map { String(format: "%.1f°C", $0.pullCoreC) } ?? "--",
                systemImage: "thermometer.sun"
            )
            StatCard(
                label: "ETA",
                value: etaString,
                systemImage: "clock"
            )
        }
    }

    private var etaString: String {
        guard let eta = frame?.etaToPullS else { return "--" }
        if eta < 60 { return "\(Int(eta.rounded()))s" }
        let min = Int(eta / 60)
        let sec = Int(eta.truncatingRemainder(dividingBy: 60).rounded())
        return sec == 0 ? "\(min) min" : "\(min)m \(sec)s"
    }
}
