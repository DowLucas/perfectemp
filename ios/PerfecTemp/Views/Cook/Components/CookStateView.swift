import SwiftUI
import PerfecTempEngine

struct CookStateView: View {
    let frame: CookFrame?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let frame {
                stateBadge(state: frame.state)

                if !frame.advice.isEmpty {
                    Text(frame.advice)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.orange)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private func stateBadge(state: CookState) -> some View {
        let info = stateInfo(state)
        return Text(info.label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(info.color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(info.color.opacity(0.15), in: Capsule())
    }

    private func stateInfo(_ state: CookState) -> (label: String, color: Color) {
        switch state {
        case .heating:         return ("Heating",    .blue)
        case .approachingPull: return ("Approaching", .orange)
        case .pullNow:         return ("Pull Now!",  .red)
        case .resting:         return ("Resting",    .purple)
        case .done:            return ("Done",       .green)
        case .overshot:        return ("Overshot",   .red)
        }
    }
}
