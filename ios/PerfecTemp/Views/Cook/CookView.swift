import SwiftUI
import PerfecTempEngine

struct CookView: View {
    let probeID: UUID

    @Environment(BLEManager.self) private var ble

    /// Built once from persisted SetupViewModel config + live session.
    @State private var vm: CookViewModel?
    @State private var configError = false

    var body: some View {
        Group {
            if let vm {
                cookBody(vm: vm)
            } else if configError {
                ContentUnavailableView {
                    Label("Setup Error", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Could not build cook configuration. Go back and try again.")
                }
            } else {
                ProgressView("Starting cook…")
            }
        }
        .navigationTitle("Active Cook")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { buildVM() }
    }

    // MARK: -

    private func buildVM() {
        guard vm == nil else { return }
        let setup = SetupViewModel()
        guard
            let session = ble.sessions[probeID],
            let config = setup.makeConfig()
        else {
            configError = true
            return
        }
        vm = CookViewModel(session: session, config: config)
    }

    @ViewBuilder
    private func cookBody(vm: CookViewModel) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                // Probe header
                probeHeader(vm: vm)

                // Temperature gauge
                TempGaugeView(frame: vm.frame)
                    .padding(.vertical, 8)

                VStack(spacing: 12) {
                    CookStateView(frame: vm.frame)
                    ProbeWarningBanner(warnings: vm.frame?.warnings ?? [])
                    MetricsRowView(frame: vm.frame)

                    if let frame = vm.frame {
                        TextureProgressView(
                            frame: frame,
                            doneness: vm.engine.config.doneness
                        )
                        SafetyLedgerView(
                            safety: frame.safety,
                            allSatisfied: frame.allSafetySatisfied
                        )
                    }

                    TempChartView(
                        readings: ble.sessions[probeID]?.readings ?? [],
                        pullC: vm.frame?.pullCoreC,
                        targetC: vm.frame?.targetCoreC
                    )
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 24)
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button(role: .destructive) {
                        vm.stop()
                    } label: {
                        Label("End Cook", systemImage: "stop.fill")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }

    @ViewBuilder
    private func probeHeader(vm: CookViewModel) -> some View {
        if let session = ble.sessions[probeID] {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.name ?? "Probe")
                        .font(.subheadline.weight(.medium))
                    Text("\(vm.engine.config.profile.label) · \(vm.engine.config.doneness.label)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                ConnectionBadgeView(state: session.connectionState)
            }
            .padding(.horizontal)
        }
    }
}
