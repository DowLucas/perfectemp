import SwiftUI
import PerfecTempEngine

struct SafetyLedgerView: View {
    let safety: [SafetyEntry]
    let allSatisfied: Bool

    /// Only render when at least one entry is binding (i.e. ground/poultry)
    var shouldShow: Bool {
        safety.contains { $0.binding }
    }

    var body: some View {
        if shouldShow {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: allSatisfied ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                        .foregroundStyle(allSatisfied ? .green : .orange)
                    Text("Pathogen Safety")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                ForEach(safety.filter { $0.binding }, id: \.pathogenId) { entry in
                    SafetyEntryRow(entry: entry)
                }
            }
            .padding(12)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

private struct SafetyEntryRow: View {
    let entry: SafetyEntry

    private var fraction: Double {
        guard entry.logReductionRequired > 0 else { return 1 }
        return min(1, entry.logReductionAccumulated / entry.logReductionRequired)
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(entry.pathogenName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.1f / %.0f log",
                            entry.logReductionAccumulated,
                            entry.logReductionRequired))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: fraction)
                .tint(entry.satisfied ? .green : .orange)
                .animation(.easeInOut(duration: 0.4), value: fraction)
        }
    }
}
