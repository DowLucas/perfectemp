import Foundation

public enum CookState: String, Sendable, Codable {
    case heating
    case approachingPull = "approaching_pull"
    case pullNow = "pull_now"
    case resting
    case done
    case overshot
}

public struct SafetyEntry: Sendable, Hashable, Codable {
    public let pathogenId: String
    public let pathogenName: String
    public let logReductionAccumulated: Double
    public let logReductionRequired: Double
    public let surfaceCredited: Bool
    public let binding: Bool
    public let satisfied: Bool
}

public struct CookFrame: Sendable, Codable {
    public let tS: Double
    public let probeC: Double
    public let filteredC: Double
    public let rateCPerMin: Double

    public let targetCoreC: Double
    public let pullCoreC: Double
    public let etaToPullS: Double?
    /// Seconds until it is right to pull: at the pull temperature *and* safe.
    /// 0 when that moment has come, nil when it cannot be forecast.
    public let etaToReadyS: Double?
    /// Core temperature at that moment. Higher than `pullCoreC` when the log
    /// reduction closes after the target temperature has been passed.
    public let readyCoreC: Double
    /// The log reduction is the last thing to wait for, so ready means "safe"
    /// rather than "at the target temperature".
    public let isWaitingForSafety: Bool
    public let projectedPeakC: Double
    /// Peak a perfectly timed pull gives: the doneness target, or higher when
    /// safety forced a later pull. Scores compare against this.
    public let idealPeakC: Double
    /// Seconds left of the planned rest. Nil unless resting.
    public let restRemainingS: Double?

    public let textureWindowPosition: Double  // 0..1

    public let safety: [SafetyEntry]
    public let allSafetySatisfied: Bool

    public let state: CookState
    public let advice: String
    public let warnings: [String]

    /// This reading can be shown as the temperature of the meat.
    public let isReadingMeat: Bool
    /// Seconds since the readings stopped looking like the meat, while it is
    /// still on the heat. Nil when all is well.
    public let probeDoubtS: Double?
}

/// One point on a temperature curve. `tS` is on the same clock as the samples.
public struct CurvePoint: Sendable, Hashable, Codable {
    public let tS: Double
    public let tempC: Double

    public init(tS: Double, tempC: Double) {
        self.tS = tS
        self.tempC = tempC
    }
}

public struct CookConfig: Sendable {
    public let profile: MeatProfile
    public let doneness: DonenessLevel
    public let thicknessM: Double
    public let cookMethod: CookMethod
    public let restTented: Bool
    public let restEnvironmentC: Double
    public let ambientC: Double

    public init(profile: MeatProfile, doneness: DonenessLevel,
                thicknessM: Double, cookMethod: CookMethod,
                restTented: Bool = true, restEnvironmentC: Double = 22,
                ambientC: Double = 180) {
        self.profile = profile; self.doneness = doneness
        self.thicknessM = thicknessM; self.cookMethod = cookMethod
        self.restTented = restTented; self.restEnvironmentC = restEnvironmentC
        self.ambientC = ambientC
    }
}
