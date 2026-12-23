import SwiftUI

struct ProbeWarningBanner: View {
    let warnings: [String]

    private var messages: [String] {
        warnings.compactMap { warningMessage(for: $0) }
    }

    var body: some View {
        if !messages.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(messages, id: \.self) { message in
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.coal)
                }
            }
            .card(tint: Theme.coal)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func warningMessage(for code: String) -> String? {
        switch code {
        case "probe_suspect":
            return "Probe reading looks unusual. Check placement."
        case "telemetry_gap":
            return "Telemetry gap detected. Safety tracking paused."
        case "clock_skew":
            return "Clock skew detected. Timestamp out of order."
        default:
            return nil
        }
    }
}
