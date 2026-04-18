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
    public let projectedPeakC: Double

    public let textureWindowPosition: Double  // 0..1

    public let safety: [SafetyEntry]
    public let allSafetySatisfied: Bool

    public let state: CookState
    public let advice: String
    public let warnings: [String]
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
