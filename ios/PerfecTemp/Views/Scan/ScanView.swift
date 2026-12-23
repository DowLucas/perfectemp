import SwiftUI
import SwiftData

/// Onboarding screen that walks the user from "power on your probe" → connected
/// in a single flow. Auto-advances to `SetupView` as soon as a probe reports
/// `.connected`, so the user doesn't have to tap a list row.
struct ScanView: View {
    @Binding var path: NavigationPath
    @Environment(BLEManager.self) private var ble
    @Environment(\.modelContext) private var modelContext

    /// Set once we've navigated so we don't push twice on re-renders.
    @State private var pushedProbeID: UUID?
    /// True once the automatic post-connection navigation has fired.
    @State private var hasAutoAdvanced = false
    /// Shown after a few seconds with no probe — nudges the user to troubleshoot.
    @State private var showTroubleshooting = false
    /// In-progress cook found at connection time, awaiting user choice.
    @State private var resumeCandidate: CookRecord?
    /// Probe ID that triggered the resume prompt — needed to navigate after choice.
    @State private var resumeProbeID: UUID?

    private var connectedSession: ProbeSession? {
        ble.sessions.values.first { $0.connectionState == .connected }
    }

    private var workingSession: ProbeSession? {
        // The first non-disconnected session — for the "Connecting..." message.
        ble.sessions.values.first { $0.connectionState != .disconnected }
    }

    /// The probe is connected and we've already auto-advanced once (the user
    /// came back here, e.g. after finishing a cook) — offer a manual start.
    private var readyForAnotherCook: Bool {
        connectedSession != nil && hasAutoAdvanced
    }

    var body: some View {
        VStack(spacing: 28) {
            Spacer()

            statusIcon
                .frame(width: 220, height: 220)
                .frame(maxWidth: .infinity)

            VStack(spacing: 10) {
                Text(headline)
                    .font(.title.weight(.bold))
                    .multilineTextAlignment(.center)
                    .contentTransition(.opacity)
                Text(subhead)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .animation(.easeInOut(duration: 0.3), value: headline)

            if showTroubleshooting && connectedSession == nil {
                troubleshootingCard
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .padding(.horizontal, 8)
            }

            Spacer()

            if !ble.isBluetoothOn {
                bluetoothOffCTA
            } else if readyForAnotherCook, let id = connectedSession?.id {
                Button {
                    advance(probeID: id)
                } label: {
                    Label("Start a cook", systemImage: "flame.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(Theme.screenPadding)
        .background(Theme.background.ignoresSafeArea())
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: readyForAnotherCook)
        .navigationTitle("PerfecTemp")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: connectedSession?.id) { _, new in new != nil }
        .onAppear { startIfNeeded() }
        .onChange(of: ble.isBluetoothOn) { _, on in
            if on { startIfNeeded() }
        }
        .onChange(of: connectedSession?.id) { _, id in
            guard let id, pushedProbeID != id else { return }
            pushedProbeID = id
            // brief delay so the user sees the "Connected!" confirmation
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                advance(probeID: id)
                hasAutoAdvanced = true
            }
        }
        .confirmationDialog(
            resumePrompt,
            isPresented: Binding(
                get: { resumeCandidate != nil },
                set: { if !$0 { resumeCandidate = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Resume Cook") {
                if let probeID = resumeProbeID, let id = resumeCandidate?.id {
                    resumeCandidate = nil
                    path.append(AppRoute.cook(probeID: probeID, resumeRecordID: id))
                }
            }
            Button("Start New", role: .destructive) {
                if let record = resumeCandidate {
                    ResumeService.discard(record, in: modelContext)
                }
                if let probeID = resumeProbeID {
                    resumeCandidate = nil
                    path.append(AppRoute.setup(probeID: probeID))
                }
            }
            Button("Cancel", role: .cancel) {
                resumeCandidate = nil
            }
        } message: {
            if let r = resumeCandidate {
                Text(resumeMessage(for: r))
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
            ZStack {
                Circle().fill(Theme.done.opacity(0.14))
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 96))
                    .foregroundStyle(Theme.done)
                    .symbolEffect(.bounce, value: session.id)
            }
            .transition(.scale(scale: 0.6).combined(with: .opacity))
            .accessibilityLabel("Connected to \(session.name ?? "probe")")
        } else if workingSession != nil {
            ZStack {
                PulseRings(color: Theme.amber, period: 1.2)
                probeGlyph(color: Theme.amber)
            }
        } else if ble.isBluetoothOn {
            ZStack {
                PulseRings(color: Theme.ember)
                probeGlyph(color: Theme.ember)
            }
        } else {
            Image(systemName: "bolt.slash.circle")
                .font(.system(size: 96))
                .foregroundStyle(.secondary)
        }
    }

    private func probeGlyph(color: Color) -> some View {
        Image(systemName: "thermometer.medium")
            .font(.system(size: 44, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 96, height: 96)
            .background(color.gradient, in: Circle())
            .shadow(color: color.opacity(0.5), radius: 16)
    }

    private var headline: String {
        if let session = connectedSession {
            return readyForAnotherCook ? "Probe ready" : "Connected to \(session.name ?? "probe")"
        }
        if let session = workingSession {
            return "Connecting to \(session.name ?? "probe")..."
        }
        if !ble.isBluetoothOn {
            return "Bluetooth is off"
        }
        return "Looking for your probe…"
    }

    private var resumePrompt: String {
        "Continue your cook?"
    }

    private func resumeMessage(for record: CookRecord) -> String {
        let started = record.startedAt.formatted(.relative(presentation: .named))
        return "\(record.profileLabel) · \(record.donenessLabel) — started \(started)."
    }

    private var subhead: String {
        if connectedSession != nil {
            return readyForAnotherCook ? "What are we cooking next?" : "Taking you to cook setup."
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
        .card()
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
        }
        .buttonStyle(PrimaryButtonStyle())
    }

    // MARK: - Actions

    /// Go to setup, or offer to resume if a cook is still in progress.
    private func advance(probeID id: UUID) {
        if let active = ResumeService.latestActive(in: modelContext) {
            resumeProbeID = id
            resumeCandidate = active
        } else {
            path.append(AppRoute.setup(probeID: id))
        }
    }

    private func startIfNeeded() {
        guard ble.isBluetoothOn, !ble.isScanning else { return }
        ble.startScan()
    }
}
