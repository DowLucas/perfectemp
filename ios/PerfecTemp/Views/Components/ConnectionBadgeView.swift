import SwiftUI

struct ConnectionBadgeView: View {
    let state: ConnectionState

    var body: some View {
        Label(label, systemImage: icon)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.15), in: Capsule())
    }

    private var label: String {
        switch state {
        case .disconnected: "Disconnected"
        case .scanning:     "Scanning"
        case .connecting:   "Connecting"
        case .connected:    "Connected"
        case .reconnecting: "Reconnecting"
        }
    }

    private var icon: String {
        switch state {
        case .disconnected: "bolt.slash"
        case .scanning:     "dot.radiowaves.left.and.right"
        case .connecting:   "bolt"
        case .connected:    "bolt.fill"
        case .reconnecting: "bolt.badge.clock"
        }
    }

    private var color: Color {
        switch state {
        case .connected:    .green
        case .connecting,
             .reconnecting: .orange
        case .scanning:     .blue
        case .disconnected: .secondary
        }
    }
}
