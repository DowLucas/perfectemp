import ActivityKit
import Foundation
import PerfecTempEngine

/// What the Lock Screen and Dynamic Island show. The system allows 4 KB, so
/// the curve travels as whole numbers.
struct CookActivityAttributes: ActivityAttributes {
    enum Phase: String, Codable, Hashable {
        case cooking, pull, late, notSafe, resting, done
    }

    struct ContentState: Codable, Hashable {
        var phase: Phase
        var coreC: Double
        /// Core temperature to pull at, and when that is expected.
        var readyC: Double
        var readyAt: Date?
        /// Ready means "safe" rather than "at temperature".
        var isWaitingForSafety: Bool
        var peakC: Double
        var restEndsAt: Date?
        var readingAt: Date
        var isProbeConnected: Bool
        /// It reads something else than the meat.
        var isProbeMoved: Bool
        var past: CompactCurve
        var ahead: CompactCurve
    }

    var cookID: UUID
    var profileID: String
}

/// A curve as seconds from its first point and tenths of a degree.
struct CompactCurve: Codable, Hashable {
    private var originS: Double
    private var seconds: [Int]
    private var tenths: [Int]

    init(_ points: [CurvePoint], limit: Int) {
        let kept = points.thinned(to: limit), origin = kept.first?.tS.rounded() ?? 0
        originS = origin
        seconds = kept.map { Int(($0.tS - origin).rounded()) }
        tenths = kept.map { Int(($0.tempC * 10).rounded()) }
    }

    var points: [CurvePoint] {
        zip(seconds, tenths).map { CurvePoint(tS: originS + Double($0), tempC: Double($1) / 10) }
    }
}
