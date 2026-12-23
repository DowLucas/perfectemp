import SwiftUI
import SwiftData
import PerfecTempEngine

struct CookView: View {
    let probeID: UUID
    /// When non-nil, resume the existing record instead of creating a new one.
    let resumeRecordID: UUID?
    @Binding var path: NavigationPath

    @Environment(BLEManager.self) private var ble
    @Environment(\.cookNotificationService) private var notificationService
    @Environment(\.modelContext) private var modelContext

    @State private var vm: CookViewModel?
    @State private var configError = false
    @State private var confirmingEnd = false
    @State private var showSummary = false
    /// Bumped each time the cook reaches `.done`, to replay the confetti.
    @State private var celebrationID = 0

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
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(vm?.engine.config.profile.label ?? "Active Cook")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { buildVM() }
        .onDisappear { vm?.detach() }
    }

    // MARK: -

    private func buildVM() {
        guard vm == nil else { return }
        guard let session = ble.sessions[probeID] else {
            configError = true
            return
        }

        if let resumeID = resumeRecordID,
           let record = fetchRecord(id: resumeID),
           let config = record.makeConfig() {
            vm = CookViewModel(session: session, config: config,
                               modelContext: modelContext,
                               existingRecord: record,
                               notificationService: notificationService)
            return
        }

        let setup = SetupViewModel()
        guard let config = setup.makeConfig() else {
            configError = true
            return
        }
        vm = CookViewModel(session: session, config: config,
                           modelContext: modelContext,
                           existingRecord: nil,
                           notificationService: notificationService)
    }

    private func fetchRecord(id: UUID) -> CookRecord? {
        var d = FetchDescriptor<CookRecord>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return (try? modelContext.fetch(d))?.first
    }

    @ViewBuilder
    private func cookBody(vm: CookViewModel) -> some View {
        let state = vm.frame?.state ?? .heating

        ScrollView {
            VStack(spacing: Theme.sectionSpacing) {
                probeHeader(vm: vm)

                CookDialView(frame: vm.frame, startTempC: vm.startTempC)
                    .padding(.horizontal, 28)
                    .padding(.top, 4)

                if let frame = vm.frame {
                    // Tuck the legend into the open bottom of the dial.
                    CookDialLegend(frame: frame)
                        .padding(.top, -36)

                    CookJourneyView(
                        state: frame.state,
                        heatFraction: CookJourney.heatFraction(
                            currentC: frame.filteredC,
                            startC: vm.startTempC ?? frame.filteredC,
                            pullC: frame.pullCoreC
                        )
                    )
                    .padding(.vertical, 6)

                    CookAdviceCard(frame: frame)
                }

                ProbeWarningBanner(warnings: vm.frame?.warnings ?? [])
                MetricsRowView(frame: vm.frame)

                if let frame = vm.frame {
                    TextureWindowView(frame: frame, doneness: vm.engine.config.doneness)
                    SafetyLedgerView(safety: frame.safety, allSatisfied: frame.allSafetySatisfied)
                }

                TempChartView(
                    readings: ble.sessions[probeID]?.readings ?? [],
                    pullC: vm.frame?.pullCoreC,
                    targetC: vm.frame?.targetCoreC
                )

                Button {
                    confirmingEnd = true
                } label: {
                    Label(state == .done ? "Finish & see score" : "End cook",
                          systemImage: state == .done ? "flag.checkered" : "stop.fill")
                }
                .buttonStyle(state == .done
                             ? PrimaryButtonStyle(color: Theme.done)
                             : PrimaryButtonStyle(color: Theme.surfaceHi, foreground: .primary))
                .padding(.top, 6)
            }
            .padding(.horizontal, Theme.screenPadding)
            .padding(.bottom, 28)
            .animation(.spring(response: 0.5, dampingFraction: 0.8), value: vm.frame?.warnings)
        }
        .overlay {
            if celebrationID > 0 {
                ConfettiBurst()
                    .id(celebrationID)
                    .ignoresSafeArea()
            }
        }
        .onChange(of: state) { _, new in
            if new == .done { celebrationID += 1 }
            #if DEBUG
            if new == .done && DemoMode.autoFinish {
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    vm.endCook()
                    showSummary = true
                }
            }
            #endif
        }
        .confirmationDialog("End this cook?", isPresented: $confirmingEnd, titleVisibility: .visible) {
            Button(state == .done ? "Finish" : "End Cook", role: state == .done ? nil : .destructive) {
                vm.endCook()
                showSummary = true
            }
            Button("Keep Cooking", role: .cancel) {}
        } message: {
            Text(state == .done
                 ? "Save this cook to your history."
                 : "Tracking stops and the cook is saved to history as it stands.")
        }
        .fullScreenCover(isPresented: $showSummary) {
            CookSummaryView(
                record: vm.record,
                score: vm.score,
                safetySatisfied: summarySafety(vm: vm),
                onDone: {
                    showSummary = false
                    path = NavigationPath()
                }
            )
        }
    }

    /// Pasteurization outcome for the summary; nil when the cut has no
    /// binding safety requirement (whole-muscle red meat, fish).
    private func summarySafety(vm: CookViewModel) -> Bool? {
        guard let frame = vm.frame, frame.safety.contains(where: \.binding) else { return nil }
        return frame.allSafetySatisfied
    }

    @ViewBuilder
    private func probeHeader(vm: CookViewModel) -> some View {
        if let session = ble.sessions[probeID] {
            HStack(spacing: 12) {
                Text(MeatStyle.forProfile(id: vm.engine.config.profile.id).emoji)
                    .font(.title2)
                    .frame(width: 44, height: 44)
                    .background(Theme.surface, in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.engine.config.doneness.label)
                        .font(.subheadline.weight(.semibold))
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("Elapsed \(Format.duration(context.date.timeIntervalSince(vm.record.startedAt)))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                ConnectionBadgeView(state: session.connectionState)
            }
        }
    }
}
