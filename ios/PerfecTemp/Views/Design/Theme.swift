import SwiftUI
import PerfecTempEngine

/// Single source of truth for PerfecTemp's look: colours, spacing, card
/// chrome and per-stage / per-meat styling. Views should reach for these
/// tokens instead of hard-coding colours so the app stays coherent.
enum Theme {

    // MARK: Brand colours

    static let ember = Color(hex: 0xFF6B2C)
    static let amber = Color(hex: 0xFFB03A)
    static let coal  = Color(hex: 0xE5383B)
    static let cool  = Color(hex: 0x4DA3FF)
    static let rest  = Color(hex: 0x9B7BFF)
    static let done  = Color(hex: 0x2FBF71)

    /// Cold → hot. Used on the dial arc, chart line and texture bar.
    static let heatGradient = [cool, amber, ember, coal]

    // MARK: Surfaces (adaptive)

    static let background = Color(light: 0xF6F3EF, dark: 0x0F0D0C)
    static let surface    = Color(light: 0xFFFFFF, dark: 0x1B1816)
    static let surfaceHi  = Color(light: 0xEFEAE4, dark: 0x282320)
    static let hairline   = Color(light: 0x000000, dark: 0xFFFFFF).opacity(0.08)

    // MARK: Metrics

    static let cardRadius: CGFloat = 20
    static let cardPadding: CGFloat = 16
    static let screenPadding: CGFloat = 16
    static let sectionSpacing: CGFloat = 14

    // MARK: Type

    /// Rounded, tabular numerals for live readouts.
    static func numeric(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}

// MARK: - Stage styling

struct StageStyle {
    let title: String
    let symbol: String
    let color: Color

    static func forState(_ state: CookState) -> StageStyle {
        switch state {
        case .heating:
            StageStyle(title: "Heating", symbol: "flame.fill", color: Theme.ember)
        case .approachingPull:
            StageStyle(title: "Almost there", symbol: "gauge.with.dots.needle.67percent", color: Theme.amber)
        case .pullNow:
            StageStyle(title: "Pull now", symbol: "hand.raised.fill", color: Theme.coal)
        case .resting:
            StageStyle(title: "Resting", symbol: "moon.zzz.fill", color: Theme.rest)
        case .done:
            StageStyle(title: "Ready to serve", symbol: "fork.knife", color: Theme.done)
        case .overshot:
            StageStyle(title: "Overshot", symbol: "exclamationmark.triangle.fill", color: Theme.coal)
        }
    }

    /// Stored `CookRecord.finalState` raw value → style.
    static func forRawState(_ raw: String) -> StageStyle {
        forState(CookState(rawValue: raw) ?? .heating)
    }
}

// MARK: - Meat styling

/// Presentation-only details for a meat profile. Kept in the app (not the
/// engine) because emoji and colours are not cook science.
struct MeatStyle {
    let emoji: String
    let tint: Color

    static func forProfile(id: String) -> MeatStyle {
        switch id {
        case "beef_steak":           MeatStyle(emoji: "🥩", tint: Theme.coal)
        case "beef_roast":           MeatStyle(emoji: "🍖", tint: Theme.coal)
        case "beef_ground":          MeatStyle(emoji: "🍔", tint: Theme.ember)
        case "lamb_chop":            MeatStyle(emoji: "🐑", tint: Theme.rest)
        case "pork_chop":            MeatStyle(emoji: "🥓", tint: Color(hex: 0xF27A9B))
        case "pork_roast":           MeatStyle(emoji: "🐖", tint: Color(hex: 0xF27A9B))
        case "turkey_breast":        MeatStyle(emoji: "🦃", tint: Theme.amber)
        case "salmon":               MeatStyle(emoji: "🐟", tint: Theme.cool)
        case let id where id.hasPrefix("chicken"):
                                     MeatStyle(emoji: "🍗", tint: Theme.amber)
        default:                     MeatStyle(emoji: "🍽️", tint: Theme.ember)
        }
    }
}

// MARK: - Doneness colour

extension DonenessLevel {
    /// Approximate interior colour of red meat at this core temperature:
    /// myoglobin stays red below ~55 °C, turns pink through ~65 °C and
    /// grey-brown above ~70 °C as it denatures.
    var interiorColor: Color {
        let stops: [(tempC: Double, rgb: (Double, Double, Double))] = [
            (50, (0.72, 0.11, 0.16)),   // rare — deep red
            (57, (0.86, 0.27, 0.33)),   // medium rare — warm red
            (63, (0.90, 0.52, 0.55)),   // medium — pink
            (68, (0.76, 0.58, 0.54)),   // medium well — faint pink
            (74, (0.56, 0.45, 0.40)),   // well — grey-brown
        ]
        let t = targetCoreC
        guard let first = stops.first, let last = stops.last else { return .gray }
        if t <= first.tempC { return Color(rgb: first.rgb) }
        if t >= last.tempC { return Color(rgb: last.rgb) }
        for (a, b) in zip(stops, stops.dropFirst()) where t <= b.tempC {
            let f = (t - a.tempC) / (b.tempC - a.tempC)
            return Color(rgb: (a.rgb.0 + (b.rgb.0 - a.rgb.0) * f,
                               a.rgb.1 + (b.rgb.1 - a.rgb.1) * f,
                               a.rgb.2 + (b.rgb.2 - a.rgb.2) * f))
        }
        return Color(rgb: last.rgb)
    }
}

// MARK: - Score styling

extension CookScore.Grade {
    var title: String {
        switch self {
        case .bullseye: "Bullseye"
        case .inWindow: "In the window"
        case .under:    "Under"
        case .over:     "Over"
        }
    }

    var symbol: String {
        switch self {
        case .bullseye: "scope"
        case .inWindow: "checkmark.seal.fill"
        case .under:    "arrow.down.circle.fill"
        case .over:     "arrow.up.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .bullseye: Theme.done
        case .inWindow: Theme.amber
        case .under:    Theme.cool
        case .over:     Theme.coal
        }
    }

    var isCelebration: Bool { self == .bullseye || self == .inWindow }
}

// MARK: - Card chrome

private struct CardModifier: ViewModifier {
    var tint: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        content
            .padding(Theme.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(Theme.surface)
                if let tint { shape.fill(tint.opacity(0.10)) }
            }
            .overlay { shape.strokeBorder(tint.map { $0.opacity(0.35) } ?? Theme.hairline) }
            .animation(.easeInOut(duration: 0.4), value: tint)
    }
}

extension View {
    /// Standard PerfecTemp card. Pass a `tint` to wash the card in a stage colour.
    func card(tint: Color? = nil) -> some View {
        modifier(CardModifier(tint: tint))
    }

    /// Small uppercase caption used as a card title.
    func cardTitleStyle() -> some View {
        font(.caption.weight(.semibold))
            .textCase(.uppercase)
            .kerning(0.6)
            .foregroundStyle(.secondary)
    }
}

/// Card header: icon + uppercase title, optional trailing detail.
struct CardHeader: View {
    let title: String
    let symbol: String
    var tint: Color = .secondary
    var detail: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(title).cardTitleStyle()
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Buttons

/// Full-width primary action with a press-down spring.
struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Theme.ember
    var foreground: Color = .white

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Subtle scale on press for tappable cards.
struct PressableCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.65), value: configuration.isPressed)
    }
}

// MARK: - Colour helpers

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    init(rgb: (Double, Double, Double)) {
        self.init(red: rgb.0, green: rgb.1, blue: rgb.2)
    }

    /// Colour that follows the system light/dark appearance.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(Color(hex: traits.userInterfaceStyle == .dark ? dark : light))
        })
    }
}

// MARK: - Formatting

enum Format {
    /// "42s", "3 min", "3m 20s", "1h 05m".
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total)s" }
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%dh %02dm", h, m) }
        return s == 0 ? "\(m) min" : "\(m)m \(s)s"
    }

    static func temp(_ c: Double, decimals: Int = 0) -> String {
        String(format: "%.\(decimals)f°", c)
    }

    /// Signed deviation, e.g. "+0.6°" / "−1.2°".
    static func deviation(_ c: Double) -> String {
        let sign = c >= 0 ? "+" : "−"
        return String(format: "%@%.1f°", sign, abs(c))
    }
}
