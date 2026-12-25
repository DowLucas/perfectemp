import Foundation

/// The moment shown for the pull. The forecast moves a little with every
/// reading. This one waits until the forecast has settled, then stays put until
/// it is clearly wrong, so there is a time to plan by.
public struct SteadyTime {
    /// Share of the time left that the shown moment may be off by.
    private static let toleranceShare = 0.13
    private static let minToleranceS = 25.0
    /// Before the first time is shown, the forecast has to stay within
    /// `settleShare` for `settleHoldShare` of the time left. Early in a cook the
    /// core has barely started to move and the forecast falls by hours.
    private static let settleShare = 0.10
    private static let settleHoldShare = 0.03
    private static let longestS = 24 * 3600.0

    public private(set) var atS: Double?
    private var candidate: (atS: Double, sinceS: Double)?

    public init() {}

    public mutating func follow(etaS: Double?, nowS: Double) {
        guard let etaS, etaS < Self.longestS else { atS = nil; candidate = nil; return }
        let forecastS = nowS + etaS
        func isOff(_ old: Double, share: Double) -> Bool { abs(forecastS - old) > max(Self.minToleranceS, etaS * share) }

        if let atS {
            if isOff(atS, share: Self.toleranceShare) { self.atS = forecastS }
        } else if let candidate, !isOff(candidate.atS, share: Self.settleShare) {
            if nowS - candidate.sinceS >= etaS * Self.settleHoldShare { atS = forecastS }
        } else {
            candidate = (forecastS, nowS)
        }
    }
}
