import Foundation

/// Heating rate for the forecast: the slope of a straight line through the last
/// few minutes, with the newest readings counting most. The quick rate of the
/// filter follows every flicker of the probe and every cycle of the oven, and
/// an hour ahead that moves the forecast by many minutes.
struct SteadyPace {
    private static let tauS = 120.0
    /// Shorter than this, a line has no direction yet.
    private static let warmUpS = 90.0

    private var lastS: Double?
    private var spanS = 0.0
    // Weighted sums over the readings. x is seconds before the last one, y is °C.
    private var weight = 0.0, sumX = 0.0, sumXX = 0.0, sumY = 0.0, sumXY = 0.0

    mutating func add(tS: Double, tempC: Double) {
        if let lastS {
            let dt = tS - lastS, keep = exp(-dt / Self.tauS)
            sumXX = keep * (sumXX - 2 * dt * sumX + dt * dt * weight)
            sumXY = keep * (sumXY - dt * sumY)
            sumX = keep * (sumX - dt * weight)
            sumY *= keep
            weight *= keep
            spanS += dt
        }
        lastS = tS
        weight += 1
        sumY += tempC
    }

    var cPerMin: Double? {
        guard spanS >= Self.warmUpS else { return nil }
        let spread = weight * sumXX - sumX * sumX
        return spread > 0 ? (weight * sumXY - sumX * sumY) / spread * 60 : nil
    }
}
