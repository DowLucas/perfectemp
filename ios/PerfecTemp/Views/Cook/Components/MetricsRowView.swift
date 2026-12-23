import SwiftUI
import PerfecTempEngine

/// Engine outputs at a glance: time to pull and the three temperatures that
/// define the cook (pull, projected peak, target).
struct MetricsRowView: View {
    let frame: CookFrame?

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            StatCard(label: "Time to pull", value: etaString,
                     systemImage: "timer", tint: Theme.ember)
            StatCard(label: "Pull at",
                     value: frame.map { String(format: "%.1f°C", $0.pullCoreC) } ?? "––",
                     systemImage: "hand.raised.fill", tint: Theme.coal)
            StatCard(label: "Projected peak",
                     value: frame.map { String(format: "%.1f°C", $0.projectedPeakC) } ?? "––",
                     systemImage: "chart.line.uptrend.xyaxis", tint: Theme.rest)
            StatCard(label: "Target",
                     value: frame.map { String(format: "%.0f°C", $0.targetCoreC) } ?? "––",
                     systemImage: "scope", tint: Theme.done)
        }
    }

    private var etaString: String {
        guard let frame else { return "––" }
        if let eta = frame.etaToPullS { return Format.duration(eta) }
        // No ETA: either already past pull, or heating too slowly to project.
        return frame.filteredC >= frame.pullCoreC ? "Reached" : "––"
    }
}
