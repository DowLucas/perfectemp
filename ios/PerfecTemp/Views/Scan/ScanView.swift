import SwiftUI

/// Onboarding screen that walks the user from "power on your probe" → connected
/// in a single flow. Auto-advances to `SetupView` as soon as a probe reports
/// `.connected`, so the user doesn't have to tap a list row.
struct ScanView: View {
    @Binding var path: NavigationPath
    @Environment(BLEManager.self) private var ble

    /// Set once we've navigated so we don't push twice on re-renders.
    @State private var pushedProbeID: UUID?
    /// Shown after a few seconds with no probe — nudges the user to troubleshoot.
    @State private var showTroubleshooting = false

    private var connectedSession: ProbeSession? {
        ble.sessions.values.first { $0.connectionState == .connected }
    }

    private var workingSession: ProbeSession? {
        // The first non-disconnected session — for the "Connecting..." message.
        ble.sessions.values.first { $0.connectionState != .disconnected }
    }

    var body: some View {
        VStack(spacing: 32) {
            Spacer()

            statusIcon
                .frame(maxWidth: .infinity)

            VStack(spacing: 12) {
                Text(headline)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text(subhead)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            if showTroubleshooting && connectedSession == nil {
                troubleshootingCard
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .padding(.horizontal, 24)
            }

            Spacer()

            if !ble.isBluetoothOn {
                bluetoothOffCTA
            }
        }
        .padding()
        .navigationTitle("PerfecTemp")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { startIfNeeded() }
        .onChange(of: ble.isBluetoothOn) { _, on in
            if on { startIfNeeded() }
        }
        .onChange(of: connectedSession?.id) { _, id in
            guard let id, pushedProbeID != id else { return }
            pushedProbeID = id
            // brief delay so the user sees the "Connected!" confirmation
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                path.append(AppRoute.setup(probeID: id))
            }
        }
        .task {
            // After 8 s with no probe, surface troubleshooting hints.
            try? await Task.sleep(for: .seconds(8))
            if connectedSession == nil && workingSession == nil {
                withAnimation { showTroubleshooting = true }
            }
        }
    }

    // MARK: - Subviews

    @ViewBuilder
    private var statusIcon: some View {
        if let session = connectedSession {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 80))
                .foregroundStyle(.green)
                .transition(.scale.combined(with: .opacity))
                .accessibilityLabel("Connected to \(session.name ?? "probe")")
        } else if workingSession != nil {
            Image(systemName: "bolt.horizontal.circle")
                .font(.system(size: 80))
                .foregroundStyle(.blue)
                .symbolEffect(.pulse, options: .repeating)
        } else if ble.isBluetoothOn {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 80))
                .foregroundStyle(.blue)
                .symbolEffect(.variableColor.iterative, options: .repeating)
        } else {
            Image(systemName: "bolt.slash.circle")
                .font(.system(size: 80))
                .foregroundStyle(.secondary)
        }
    }

    private var headline: String {
        if let session = connectedSession {
            return "Connected to \(session.name ?? "probe")"
        }
        if let session = workingSession {
            return "Connecting to \(session.name ?? "probe")..."
        }
        if !ble.isBluetoothOn {
            return "Bluetooth is off"
        }
        return "Looking for your probe…"
    }

    private var subhead: String {
        if connectedSession != nil {
            return "Taking you to cook setup."
        }
        if workingSession != nil {
            return "Hold tight — this usually takes a second."
        }
        if !ble.isBluetoothOn {
            return "Turn on Bluetooth to find your thermometer."
        }
        return "Make sure your CXL001 probe is powered on and nearby."
    }

    private var troubleshootingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Still searching?", systemImage: "lightbulb")
                .font(.subheadline.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) {
                bullet("Press and hold the probe button for 3 seconds to wake it.")
                bullet("The probe's LED should blink blue when advertising.")
                bullet("Move within ~3 metres of the probe for pairing.")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(.tertiary)
            Text(text)
        }
    }

    private var bluetoothOffCTA: some View {
        Link(destination: URL(string: UIApplication.openSettingsURLString)!) {
            Text("Open Settings")
                .font(.body.weight(.medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 24)
    }

    // MARK: - Actions

    private func startIfNeeded() {
        guard ble.isBluetoothOn, !ble.isScanning else { return }
        ble.startScan()
    }
}
