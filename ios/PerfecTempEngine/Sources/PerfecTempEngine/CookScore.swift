import Foundation

// Pure, UI-free scoring and progress maths. Lives in the engine so the
// "game" layer of the app is driven by the same measured quantities as the
// cook itself (peak core temperature vs. the doneness texture window) rather
// than by arbitrary points.

// MARK: - Journey progress

public enum CookJourney {
    /// Ordered milestones shown to the user. `overshot` is not a milestone —
    /// it is a failure branch off `pull`.
    public enum Stage: Int, CaseIterable, Sendable {
        case heat, approach, pull, rest, serve
    }

    public static func stage(for state: CookState) -> Stage {
        switch state {
        case .heating:         return .heat
        case .approachingPull: return .approach
        case .pullNow:         return .pull
        case .overshot:        return .pull
        case .resting:         return .rest
        case .done:            return .serve
        }
    }

    /// Fraction (0...1) of the way from the temperature the cook started at
    /// to the pull temperature. Returns 1 when the start is already at/above
    /// pull (nothing left to heat).
    public static func heatFraction(currentC: Double, startC: Double, pullC: Double) -> Double {
        let span = pullC - startC
        guard span > 0 else { return 1 }
        return min(1, max(0, (currentC - startC) / span))
    }

    /// Position (0...1) of `tempC` on a dial spanning `rangeC`.
    public static func dialFraction(tempC: Double, rangeC: ClosedRange<Double>) -> Double {
        let span = rangeC.upperBound - rangeC.lowerBound
        guard span > 0 else { return 0 }
        return min(1, max(0, (tempC - rangeC.lowerBound) / span))
    }

    /// Dial range for a cook: from the start temperature (or fridge-cold if
    /// unknown) up to a little past the target, so pull, target and the
    /// overshoot zone are all visible on the arc.
    public static func dialRange(startC: Double?, targetC: Double) -> ClosedRange<Double> {
        let headroomC = 4.0          // room past target to show overshoot
        let defaultStartC = 5.0      // fridge temperature
        let minSpanC = 10.0          // avoid a degenerate arc on warm starts
        let upper = targetC + headroomC
        let lower = min(startC ?? defaultStartC, upper - minSpanC)
        return lower...upper
    }
}

// MARK: - Cook score

/// How close the cook's peak core temperature landed to the chosen doneness.
public struct CookScore: Sendable, Equatable {
    public enum Grade: String, Sendable {
        /// Peak within `bullseyeToleranceC` of target.
        case bullseye
        /// Peak inside the doneness texture window.
        case inWindow = "in_window"
        /// Peak never reached the texture window.
        case under
        /// Peak went past the texture window.
        case over
    }

    /// Peak within this many °C of target counts as a bullseye.
    public static let bullseyeToleranceC = 1.0
    /// Precision points lost per °C of deviation from target.
    public static let pointsPerDegreeC = 10.0
    /// Window (samples) of the median filter used to reject single-sample
    /// probe spikes before taking the peak.
    public static let spikeFilterWindow = 5

    public let peakC: Double
    public let targetC: Double
    public let grade: Grade
    /// 0...100. `100 - pointsPerDegreeC × |peak − target|`, floored at 0.
    public let precision: Int

    /// Signed deviation of peak from target (°C). Positive = hotter.
    public var deviationC: Double { peakC - targetC }

    /// `idealPeakC` is the peak a perfectly timed pull would have given
    /// (`CookFrame.idealPeakC`). Food that has to be held until it is safe can
    /// end up above its target through no fault of the cook, so the target and
    /// the top of the window move up with it.
    public init(peakC: Double, doneness: DonenessLevel, idealPeakC: Double? = nil) {
        let shiftC = max(0, (idealPeakC ?? doneness.targetCoreC) - doneness.targetCoreC)
        self.peakC = peakC
        self.targetC = doneness.targetCoreC + shiftC
        let deviation = abs(peakC - targetC)
        self.precision = Int(max(0, 100 - Self.pointsPerDegreeC * deviation).rounded())

        let window = doneness.textureWindowC
        if peakC < window.lowerBound {
            grade = .under
        } else if peakC > window.upperBound + shiftC {
            grade = .over
        } else if deviation <= Self.bullseyeToleranceC {
            grade = .bullseye
        } else {
            grade = .inWindow
        }
    }

    /// Score a cook from its raw probe samples. Returns nil with no samples.
    public init?(samplesC: [Double], doneness: DonenessLevel, idealPeakC: Double? = nil) {
        guard let peak = Self.robustPeak(samplesC) else { return nil }
        self.init(peakC: peak, doneness: doneness, idealPeakC: idealPeakC)
    }

    /// Peak of the median-filtered series, so one glitched reading cannot
    /// turn a good cook into an "over". Falls back to the plain maximum when
    /// there are fewer samples than the filter window.
    public static func robustPeak(_ samplesC: [Double]) -> Double? {
        guard !samplesC.isEmpty else { return nil }
        let w = spikeFilterWindow
        guard samplesC.count >= w else { return samplesC.max() }
        var peak = -Double.infinity
        for i in 0...(samplesC.count - w) {
            let median = samplesC[i..<(i + w)].sorted()[w / 2]
            peak = max(peak, median)
        }
        return peak
    }
}
