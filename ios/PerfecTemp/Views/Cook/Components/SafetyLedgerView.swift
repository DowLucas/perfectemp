import SwiftUI
import PerfecTempEngine

/// Live pasteurization ledger: accumulated log₁₀ reduction per binding
/// pathogen versus what the chosen doneness requires.
struct SafetyLedgerView: View {
    let safety: [SafetyEntry]
    let allSatisfied: Bool

    /// Only render when at least one entry is binding (i.e. ground/poultry)
    var shouldShow: Bool {
        safety.contains { $0.binding }
    }

    var body: some View {
        if shouldShow {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: allSatisfied ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(allSatisfied ? Theme.done : Theme.amber)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: allSatisfied)
                    Text("Pasteurization").cardTitleStyle()
                    Spacer()
                    Text(allSatisfied ? "Safe" : "Accumulating")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(allSatisfied ? Theme.done : Theme.amber)
                }

                ForEach(safety.filter { $0.binding }, id: \.pathogenId) { entry in
                    SafetyEntryRow(entry: entry)
                }

                Text("log₁₀ reduction, integrated from core temperature over time.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .card(tint: allSatisfied ? Theme.done : nil)
        }
    }
}

private struct SafetyEntryRow: View {
    let entry: SafetyEntry

    private var fraction: Double {
        guard entry.logReductionRequired > 0 else { return 1 }
        return min(1, entry.logReductionAccumulated / entry.logReductionRequired)
    }

    private var color: Color { entry.satisfied ? Theme.done : Theme.amber }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(entry.pathogenName)
                    .font(.subheadline)
                Spacer()
                if entry.satisfied {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.done)
                        .transition(.scale.combined(with: .opacity))
                }
                Text(String(format: "%.1f / %.0f log",
                            min(entry.logReductionAccumulated, entry.logReductionRequired),
                            entry.logReductionRequired))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.surfaceHi)
                    Capsule()
                        .fill(color.gradient)
                        .frame(width: max(8, geo.size.width * fraction))
                }
            }
            .frame(height: 8)
        }
        .animation(.easeInOut(duration: 0.4), value: fraction)
        .animation(.spring(response: 0.4, dampingFraction: 0.6), value: entry.satisfied)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.pathogenName): \(Int(fraction * 100)) percent of required reduction")
    }
}
