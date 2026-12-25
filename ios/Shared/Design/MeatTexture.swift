import SwiftUI

/// Grain, marbling, bone and so on, drawn once into a 390 x 410 reference
/// area that covers the cut and scaled from there.
enum MeatTexture: Hashable {
    case steak, roast, ground, lamb, pork, porkRoast, breast, tenderloin, thigh, leg, turkey, salmon

    static let referenceSize = CGSize(width: 390, height: 410)

    struct Layer {
        let path: Path
        let color: Color
        /// Nil fills the path.
        var lineWidth: CGFloat?
        /// Bones and other single features are left out of small cards.
        var isFeature = false
    }

    var layers: [Layer] { Self.cache[self] ?? [] }

    private static let cache: [MeatTexture: [Layer]] = Dictionary(
        uniqueKeysWithValues: [.steak, .roast, .ground, .lamb, .pork, .porkRoast, .breast, .tenderloin, .thigh, .leg, .turkey, .salmon]
            .map { ($0, build($0)) }
    )

    private static func build(_ texture: MeatTexture) -> [Layer] {
        func line(_ path: Path, _ hex: UInt32, _ opacity: Double, _ width: CGFloat) -> Layer {
            Layer(path: path, color: Color(hex: hex).opacity(opacity), lineWidth: width)
        }
        switch texture {
        case .steak:
            return [line(grain(13, 96), 0xFFD9CC, 0.15, 1.6), line(grain(77, 60), 0x3A0510, 0.24, 2),
                    Layer(path: marbling, color: Color(hex: 0xFFE3D6).opacity(0.42), isFeature: true)]
        case .roast:
            return [line(fibres(3, 120, slope: 0.12, 30...90), 0xFFD9CC, 0.16, 2), line(fibres(8, 70, slope: 0.12, 30...80), 0x3A0510, 0.22, 2.4)]
        case .ground:
            return [line(dots(81, 330), 0x5E1420, 0.34, 8), line(dots(82, 260), 0xF0B0A4, 0.3, 7), line(dots(83, 60), 0xFFE6DA, 0.62, 5)]
        case .lamb:
            return [line(grain(21, 90), 0xFFE0D8, 0.2, 1.6)] + bone(x: 196, y: 188, rx: 27, ry: 17)
        case .pork:
            return [line(grain(31, 120, 8...24), 0xFFF1EA, 0.34, 1.8)]
        case .porkRoast:
            return [line(fibres(33, 110, slope: 0.08, 24...70), 0xFFF1EA, 0.3, 2)]
        case .breast:
            return [line(fibres(41, 120, slope: 0.3, 50...130), 0xFFFFFF, 0.36, 2), line(fibres(42, 50, slope: 0.3, 40...110), 0xC9705E, 0.2, 2)]
        case .tenderloin:
            return [line(fibres(44, 120, slope: 0.3, 50...130), 0xFFFFFF, 0.34, 2),
                    Layer(path: tendon, color: .white.opacity(0.7), lineWidth: 9, isFeature: true)]
        case .thigh:
            return [line(fibres(51, 80, slope: 0.2, 30...70), 0xFFE6D6, 0.24, 2),
                    Layer(path: fatPockets, color: Color(hex: 0xFBE3C6).opacity(0.75), isFeature: true)]
        case .leg:
            return [line(fibres(61, 90, slope: 0.1, 30...80), 0xFFE6D6, 0.24, 2),
                    Layer(path: legBone, color: Color(hex: 0xF6E7D0), isFeature: true)]
        case .turkey:
            return [line(fibres(71, 90, slope: 0.22, 70...170), 0xFFFFFF, 0.5, 2.4), line(fibres(72, 44, slope: 0.22, 60...150), 0xC98270, 0.18, 2.4)]
        case .salmon:
            return [line(bands, 0xFFE9D8, 0.62, 4.5)]
        }
    }

    // MARK: - Generators

    /// Short, near-level strokes.
    private static func grain(_ seed: UInt64, _ count: Int, _ length: ClosedRange<Double> = 12...40) -> Path {
        var random = SeededRandom(seed: seed)
        return Path { path in
            for _ in 0..<count {
                let l = Double.random(in: length, using: &random), bend = Double.random(in: -4...4, using: &random)
                let start = CGPoint(x: .random(in: -10...390, using: &random), y: .random(in: 40...406, using: &random))
                path.move(to: start)
                path.addQuadCurve(to: CGPoint(x: start.x + l, y: start.y + bend / 2), control: CGPoint(x: start.x + l / 2, y: start.y + bend))
            }
        }
    }

    /// Long muscle fibres that rise to the right.
    private static func fibres(_ seed: UInt64, _ count: Int, slope: Double, _ length: ClosedRange<Double>) -> Path {
        var random = SeededRandom(seed: seed)
        return Path { path in
            for _ in 0..<count {
                let l = Double.random(in: length, using: &random)
                let start = CGPoint(x: .random(in: -60...380, using: &random), y: .random(in: 25...410, using: &random))
                path.move(to: start)
                path.addQuadCurve(to: CGPoint(x: start.x + l, y: start.y - l * slope),
                                  control: CGPoint(x: start.x + l / 2, y: start.y - l * slope / 2 - 3))
            }
        }
    }

    private static func dots(_ seed: UInt64, _ count: Int) -> Path {
        var random = SeededRandom(seed: seed)
        return Path { path in
            for _ in 0..<count {
                let start = CGPoint(x: .random(in: -4...390, using: &random), y: .random(in: 40...410, using: &random))
                path.move(to: start)
                path.addLine(to: CGPoint(x: start.x + .random(in: 0.1...5, using: &random), y: start.y))
            }
        }
    }

    // MARK: - Features

    private static func bone(x: CGFloat, y: CGFloat, rx: CGFloat, ry: CGFloat) -> [Layer] {
        func oval(_ rx: CGFloat, _ ry: CGFloat) -> Path { Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)) }
        return [Layer(path: oval(rx, ry), color: Color(hex: 0xF4E3CC), isFeature: true),
                Layer(path: oval(rx * 0.62, ry * 0.55), color: Color(hex: 0xB4615A), isFeature: true)]
    }

    private static let marbling = Path { p in
        p.move(to: .init(x: -6, y: 262))
        p.addCurve(to: .init(x: 82, y: 260), control1: .init(x: 30, y: 254), control2: .init(x: 48, y: 268))
        p.addCurve(to: .init(x: 146, y: 256), control1: .init(x: 116, y: 252), control2: .init(x: 120, y: 250))
        p.addCurve(to: .init(x: 66, y: 274), control1: .init(x: 124, y: 266), control2: .init(x: 100, y: 274))
        p.addCurve(to: .init(x: -6, y: 270), control1: .init(x: 32, y: 274), control2: .init(x: 20, y: 274))
        p.closeSubpath()
        p.move(to: .init(x: 150, y: 182))
        p.addCurve(to: .init(x: 232, y: 172), control1: .init(x: 176, y: 170), control2: .init(x: 200, y: 184))
        p.addCurve(to: .init(x: 150, y: 182), control1: .init(x: 216, y: 190), control2: .init(x: 180, y: 198))
        p.closeSubpath()
    }

    private static let tendon = Path { p in
        p.move(to: .init(x: -10, y: 280))
        p.addCurve(to: .init(x: 190, y: 190), control1: .init(x: 60, y: 250), control2: .init(x: 120, y: 212))
        p.addCurve(to: .init(x: 400, y: 130), control1: .init(x: 260, y: 168), control2: .init(x: 330, y: 140))
    }

    private static let fatPockets = Path { p in
        for (x, y) in [(96.0, 212.0), (232, 162), (250, 330)] {
            p.move(to: .init(x: x, y: y))
            p.addCurve(to: .init(x: x + 70, y: y - 22), control1: .init(x: x + 24, y: y - 18), control2: .init(x: x + 52, y: y - 10))
            p.addCurve(to: .init(x: x, y: y), control1: .init(x: x + 62, y: y - 2), control2: .init(x: x + 30, y: y + 10))
            p.closeSubpath()
        }
    }

    private static let legBone = Path { p in
        p.move(to: .init(x: 152, y: 188))
        p.addCurve(to: .init(x: 130, y: 198), control1: .init(x: 142, y: 178), control2: .init(x: 126, y: 186))
        p.addCurve(to: .init(x: 144, y: 216), control1: .init(x: 120, y: 206), control2: .init(x: 130, y: 222))
        p.addCurve(to: .init(x: 420, y: 210), control1: .init(x: 174, y: 212), control2: .init(x: 264, y: 208))
        p.addLine(to: .init(x: 420, y: 188))
        p.addCurve(to: .init(x: 152, y: 188), control1: .init(x: 304, y: 192), control2: .init(x: 204, y: 194))
        p.closeSubpath()
    }

    private static let bands = Path { p in
        for x in stride(from: -90.0, through: 390, by: 46) {
            p.move(to: .init(x: x, y: 0))
            p.addCurve(to: .init(x: x + 60, y: 212), control1: .init(x: x + 46, y: 110), control2: .init(x: x + 58, y: 160))
            p.addCurve(to: .init(x: x - 6, y: 422), control1: .init(x: x + 58, y: 270), control2: .init(x: x + 40, y: 350))
        }
    }
}

/// Fixed-seed generator, so a cut looks the same every time it is drawn.
private struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }

    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state &* 0x2545_F491_4F6C_DD1D
    }
}
