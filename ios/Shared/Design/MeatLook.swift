import SwiftUI
import PerfecTempEngine

/// How a cut looks: interior colour by temperature, crust, texture and names.
/// Presentation only, so it lives outside the engine.
struct MeatLook {
    /// Interior colour against core temperature.
    struct Ramp {
        let stops: [(tempC: Double, rgb: RGB)]

        init(_ stops: [(Double, UInt32)]) { self.stops = stops.map { ($0.0, RGB(hex: $0.1)) } }

        func color(at tempC: Double) -> Color {
            guard let first = stops.first, let last = stops.last else { return .gray }
            if tempC <= first.tempC { return first.rgb.color }
            for (a, b) in zip(stops, stops.dropFirst()) where tempC <= b.tempC {
                return a.rgb.mixed(with: b.rgb, (tempC - a.tempC) / (b.tempC - a.tempC)).color
            }
            return last.rgb.color
        }
    }

    struct Crust {
        let line, highlight, light, dark: Color

        init(_ line: UInt32, _ highlight: UInt32, _ light: UInt32, _ dark: UInt32) {
            self.line = Color(hex: line); self.highlight = Color(hex: highlight)
            self.light = Color(hex: light); self.dark = Color(hex: dark)
        }
    }

    /// Sentence-case name, such as "Beef steak".
    let name: String
    let shortName: String
    let ramp: Ramp
    let crust: Crust
    let texture: MeatTexture
    /// Numbers on this meat are dark.
    let isPale: Bool
    /// Width of the fat rim along the bottom, 0 for none.
    var fatRim: CGFloat = 0

    /// Mid-sentence name.
    var noun: String { name.prefix(1).lowercased() + name.dropFirst() }

    func ink(at tempC: Double) -> Color { isPale || tempC >= 59 ? Palette.ink : .white }

    static func forProfile(id: String) -> MeatLook { all[id] ?? all["beef_steak"]! }

    private static let all: [String: MeatLook] = [
        "beef_steak": .init(name: "Beef steak", shortName: "Steak", ramp: .beef, crust: .beef, texture: .steak, isPale: false),
        "beef_roast": .init(name: "Beef roast", shortName: "Roast", ramp: .beef, crust: .beef, texture: .roast, isPale: false, fatRim: 13),
        "beef_ground": .init(name: "Ground beef", shortName: "Ground", ramp: .ground, crust: .beef, texture: .ground, isPale: false),
        "lamb_chop": .init(name: "Lamb chop", shortName: "Lamb", ramp: .lamb, crust: .beef, texture: .lamb, isPale: false, fatRim: 13),
        "pork_chop": .init(name: "Pork chop", shortName: "Pork", ramp: .pork, crust: .pork, texture: .pork, isPale: true, fatRim: 14),
        "pork_roast": .init(name: "Pork roast", shortName: "Pork", ramp: .pork, crust: .skin, texture: .porkRoast, isPale: true, fatRim: 19),
        "chicken_breast": .init(name: "Chicken breast", shortName: "Breast", ramp: .chicken, crust: .chicken, texture: .breast, isPale: true),
        "chicken_tenderloin": .init(name: "Chicken tenderloin", shortName: "Tender", ramp: .chicken, crust: .chicken, texture: .tenderloin, isPale: true),
        "chicken_thigh": .init(name: "Chicken thigh", shortName: "Thigh", ramp: .darkPoultry, crust: .skin, texture: .thigh, isPale: true),
        "chicken_leg_bone_in": .init(name: "Chicken leg", shortName: "Leg", ramp: .darkPoultry, crust: .skin, texture: .leg, isPale: true),
        "turkey_breast": .init(name: "Turkey breast", shortName: "Turkey", ramp: .turkey, crust: .skin, texture: .turkey, isPale: true),
        "salmon": .init(name: "Salmon", shortName: "Salmon", ramp: .salmon, crust: .salmon, texture: .salmon, isPale: true),
    ]
}

extension MeatLook.Ramp {
    static let beef = Self([(5, 0x70122C), (42, 0x98142C), (50, 0xB81C29), (57, 0xDB4554), (63, 0xE28288), (68, 0xC2948A), (74, 0x8F7366), (95, 0x684432)])
    static let lamb = Self([(5, 0x8E1E38), (40, 0xB02A42), (52, 0xCF3A4E), (57, 0xDE6070), (63, 0xE39A98), (71, 0xA88074)])
    static let pork = Self([(5, 0xD4777F), (45, 0xE08B8E), (55, 0xE79C98), (63, 0xF0C0B2), (71, 0xE6CDBB)])
    static let chicken = Self([(5, 0xE08E84), (40, 0xEBA998), (54, 0xF2CBB2), (62, 0xF9E6CE), (70, 0xF3DDBC)])
    static let darkPoultry = Self([(5, 0xB45C66), (40, 0xC4746F), (55, 0xD49A86), (64, 0xDDB096), (75, 0xCFA07C)])
    static let turkey = Self([(5, 0xDDA09A), (40, 0xECBDAB), (54, 0xF5DAC6), (62, 0xFBEFDF), (70, 0xF4E5CD)])
    static let ground = Self([(5, 0xA8243A), (45, 0xB43E48), (58, 0xB46A62), (66, 0xA47464), (71, 0x8A6452)])
    static let salmon = Self([(5, 0xE4532C), (35, 0xEE6A3A), (44, 0xF58D60), (52, 0xFBB792), (60, 0xF8D2BA)])
}

extension MeatLook.Crust {
    static let beef = Self(0x2B120A, 0xC98552, 0x8A5A40, 0x5A2E1B)
    static let pork = Self(0x4F2712, 0xE6AC70, 0xC08A60, 0x925C36)
    static let chicken = Self(0x7A4417, 0xF6C878, 0xE2B07A, 0xC68A4C)
    static let skin = Self(0x6A3410, 0xF2AE55, 0xD79A5C, 0xB06F33)
    static let salmon = Self(0xA0502C, 0xFFD9B8, 0xFBC3A2, 0xF2A077)
}

// MARK: - Doneness words

extension DonenessLevel {
    /// Plain word for this level on a given cut.
    func word(for profileID: String) -> String {
        switch (profileID, id) {
        case ("beef_ground", _): "Cooked through"
        case ("salmon", _): "Flaky, moist"
        case (_, "fsis_safe"): "Slight pink"
        case ("pork_chop", "rare"), ("pork_roast", "rare"): "Rare"
        default: label.prefix(1) + label.dropFirst().lowercased()
        }
    }
}
