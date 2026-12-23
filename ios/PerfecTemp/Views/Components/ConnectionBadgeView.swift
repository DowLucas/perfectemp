import SwiftUI

struct ConnectionBadgeView: View {
    let state: ConnectionState

    var body: some View {
        Label(label, systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(color.opacity(0.15), in: Capsule())
            .animation(.easeInOut(duration: 0.3), value: label)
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
        case .connected:    Theme.done
        case .connecting,
             .reconnecting: Theme.amber
        case .scanning:     Theme.cool
        case .disconnected: .secondary
        }
    }
}
