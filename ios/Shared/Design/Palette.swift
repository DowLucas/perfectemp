import SwiftUI

/// Colours and type for the "cut and curve" look. One dark kitchen surface,
/// meat colours on top of it, and a single alarm colour for "pull it now".
enum Palette {
    static let background = Color(hex: 0x170A09)
    static let card = Color(hex: 0x241210)
    static let control = Color(hex: 0x3A1D17)
    static let text = Color(hex: 0xFFF3EC)
    static let secondary = Color(hex: 0xE0C4B8)
    /// Number colour on pale meat.
    static let ink = Color(hex: 0x2B0B0C)
    static let pull = Color(hex: 0xFF5A2B)
    static let pullInk = Color(hex: 0x1C0906)
    /// The alarm colour as text on a dark surface.
    static let alert = Color(hex: 0xFF8A5E)
    static let progress = Color(hex: 0xF7E0C4)
    static let forecast = Color(hex: 0xFFE3D6)
}

extension Font {
    /// Numbers and headings. Fixed size: these are already far larger than
    /// body text, and the cut is laid out around them.
    static func display(_ size: CGFloat) -> Font {
        .custom("BigShoulders-ExtraBold", fixedSize: size)
    }

    static func body(_ size: CGFloat, strong: Bool = false) -> Font {
        .custom(strong ? "InstrumentSans-SemiBold" : "InstrumentSans-Medium", size: size, relativeTo: .body)
            .monospacedDigit()
    }
}

/// A colour that can be mixed.
struct RGB: Hashable {
    let red, green, blue: Double

    init(hex: UInt32) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
    }

    private init(red: Double, green: Double, blue: Double) {
        self.red = red; self.green = green; self.blue = blue
    }

    func mixed(with other: RGB, _ share: Double) -> RGB {
        RGB(red: red + (other.red - red) * share,
            green: green + (other.green - green) * share,
            blue: blue + (other.blue - blue) * share)
    }

    var color: Color { Color(red: red, green: green, blue: blue) }
}

extension Color {
    init(hex: UInt32) { self = RGB(hex: hex).color }
}
