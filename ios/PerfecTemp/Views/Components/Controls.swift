import PerfecTempEngine
import SwiftUI

/// The one big button at the bottom of a screen.
struct CookButtonStyle: ButtonStyle {
    enum Kind { case light, dark, quiet }

    let kind: Kind
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body(17, strong: true))
            .multilineTextAlignment(.center)
            .foregroundStyle(kind == .light ? Color(hex: 0x3A0510) : .white)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: 560, minHeight: 56)
            .background(background, in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
    }

    private var background: Color {
        switch kind {
        case .light: .white
        case .dark: Palette.pullInk
        case .quiet: Palette.control
        }
    }
}

extension ButtonStyle where Self == CookButtonStyle {
    static func cook(_ kind: CookButtonStyle.Kind) -> CookButtonStyle { .init(kind: kind) }
}

extension View {
    /// Trims the empty space Big Shoulders carries above and below its digits.
    func trimmedDisplay(_ size: CGFloat) -> some View {
        padding(.top, -0.185 * size).padding(.bottom, -0.21 * size)
    }
}

/// Text that changes colour where the cooked part of the cut ends.
struct SplitInk<Content: View>: View {
    let splitX: CGFloat
    let left: Color
    let right: Color
    @ViewBuilder let content: Content

    var body: some View {
        content
            .foregroundStyle(left)
            .mask(alignment: .leading) { Rectangle().frame(width: max(0, splitX)).padding(.vertical, -60) }
            .overlay(alignment: .leading) {
                content
                    .foregroundStyle(right)
                    .mask { Rectangle().padding(.leading, max(0, splitX)).padding(.trailing, -400).padding(.vertical, -60) }
                    .accessibilityHidden(true)
            }
    }
}

/// How far each required kill has come.
struct KillBars: View {
    let safety: [SafetyEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Killing bacteria").font(.body(15, strong: true))
            ForEach(safety.filter(\.binding), id: \.pathogenId) { entry in
                let share = min(1, entry.logReductionAccumulated / entry.logReductionRequired)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(Self.name(entry.pathogenId)).font(.body(15, strong: true))
                        Spacer()
                        Text(entry.satisfied ? "Done" : "\(Int(share * 100))% done")
                            .font(.body(15))
                            .foregroundStyle(Palette.secondary)
                    }
                    Capsule()
                        .fill(Palette.control)
                        .frame(height: 10)
                        .overlay(alignment: .leading) {
                            GeometryReader { geo in
                                Capsule().fill(Palette.progress).frame(width: geo.size.width * share)
                            }
                        }
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private static func name(_ id: String) -> String {
        if id.hasPrefix("salmonella") { return "Salmonella" }
        if id.hasPrefix("listeria") { return "Listeria" }
        return "E. coli"
    }
}

/// Words for where a peak temperature lands.
struct Outcome {
    let score: CookScore
    private let config: CookConfig

    init(peakC: Double, config: CookConfig, idealPeakC: Double?) {
        score = CookScore(peakC: peakC, doneness: config.doneness, idealPeakC: idealPeakC)
        self.config = config
    }

    private var target: String { config.doneness.word(for: config.profile.id) }

    /// One or two words, such as "Medium rare" or "Drier".
    var short: String {
        switch score.grade {
        case .bullseye, .inWindow: return target
        case .under, .over:
            if let other = config.profile.doneness.first(where: { $0.textureWindowC.contains(score.peakC) && $0.id != config.doneness.id }) {
                return other.word(for: config.profile.id)
            }
            return score.grade == .over ? "Drier" : "Just short"
        }
    }

    var sentence: String {
        switch score.grade {
        case .bullseye: "Right on \(target.lowercased())"
        case .inWindow: "Within \(target.lowercased())"
        case .under: "Just short of \(target.lowercased())"
        case .over: "Past \(target.lowercased())"
        }
    }
}
