import SwiftUI
import PerfecTempEngine

/// Five-milestone progress track: Heat → Approach → Pull → Rest → Serve.
/// The connector after "Heat" fills with real heat progress (start → pull
/// temperature) so the track moves continuously, not only on state changes.
struct CookJourneyView: View {
    let state: CookState
    /// 0...1, start temperature → pull temperature.
    let heatFraction: Double

    private var current: CookJourney.Stage { CookJourney.stage(for: state) }
    private var style: StageStyle { .forState(state) }

    private static let nodeSize: CGFloat = 30

    private func label(_ stage: CookJourney.Stage) -> String {
        switch stage {
        case .heat:     "Heat"
        case .approach: "Approach"
        case .pull:     "Pull"
        case .rest:     "Rest"
        case .serve:    "Serve"
        }
    }

    private func symbol(_ stage: CookJourney.Stage) -> String {
        switch stage {
        case .heat:     "flame.fill"
        case .approach: "gauge.with.dots.needle.67percent"
        case .pull:     state == .overshot ? "exclamationmark" : "hand.raised.fill"
        case .rest:     "moon.zzz.fill"
        case .serve:    "fork.knife"
        }
    }

    /// How full the connector leaving `stage` is.
    private func connectorFill(after stage: CookJourney.Stage) -> Double {
        if stage.rawValue < current.rawValue { return 1 }
        if stage == current && stage == .heat { return heatFraction }
        return 0
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(CookJourney.Stage.allCases, id: \.rawValue) { stage in
                VStack(spacing: 6) {
                    node(stage)
                    Text(label(stage))
                        .font(.caption2.weight(stage == current ? .bold : .medium))
                        .foregroundStyle(stage == current ? style.color : .secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(width: Self.nodeSize)

                if stage != .serve {
                    connector(fill: connectorFill(after: stage))
                        .frame(height: Self.nodeSize)
                        .padding(.horizontal, 6)
                }
            }
        }
        .padding(.horizontal, 14)
        .animation(.spring(response: 0.5, dampingFraction: 0.75), value: state)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stage \(current.rawValue + 1) of 5: \(style.title)")
    }

    @ViewBuilder
    private func node(_ stage: CookJourney.Stage) -> some View {
        let isDone = stage.rawValue < current.rawValue || state == .done
        let isCurrent = stage == current && state != .done

        ZStack {
            Circle()
                .fill(isDone ? Theme.done : (isCurrent ? style.color : Theme.surfaceHi))
            Image(systemName: isDone ? "checkmark" : symbol(stage))
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(isDone || isCurrent ? .white : .secondary)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: Self.nodeSize, height: Self.nodeSize)
        .scaleEffect(isCurrent ? 1.15 : 1)
        // Halo sits in the background so it cannot inflate the node's layout.
        .background {
            if isCurrent {
                PulseRings(color: style.color, ringCount: 2, period: 1.8)
                    .frame(width: Self.nodeSize * 1.9, height: Self.nodeSize * 1.9)
            }
        }
    }

    private func connector(fill: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.surfaceHi)
                Capsule()
                    .fill(LinearGradient(colors: [Theme.done, style.color],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: geo.size.width * fill)
                    .animation(.easeInOut(duration: 0.6), value: fill)
            }
            .frame(height: 4)
            .frame(maxHeight: .infinity, alignment: .center)
        }
    }
}

// MARK: - Advice

/// The engine's current instruction, washed in the stage colour.
struct CookAdviceCard: View {
    let frame: CookFrame

    private var style: StageStyle { .forState(frame.state) }
    private var isUrgent: Bool { frame.state == .pullNow || frame.state == .overshot }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: style.symbol)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(style.color.gradient, in: Circle())
                .symbolEffect(.bounce, value: frame.state)
                .symbolEffect(.pulse, options: .repeating, isActive: isUrgent)

            VStack(alignment: .leading, spacing: 3) {
                Text(style.title)
                    .font(isUrgent ? .title3.weight(.heavy) : .headline)
                    .foregroundStyle(style.color)
                    .contentTransition(.opacity)
                if !frame.advice.isEmpty {
                    Text(frame.advice)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .card(tint: style.color)
        .animation(.spring(response: 0.45, dampingFraction: 0.75), value: frame.state)
        .accessibilityElement(children: .combine)
    }
}
