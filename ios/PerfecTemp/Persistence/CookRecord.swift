import Foundation
import SwiftData
import PerfecTempEngine

// MARK: - TemperatureSamplePayload
// Lightweight Codable DTO — intentionally decoupled from the BLE layer's TemperatureSample.

struct TemperatureSamplePayload: Codable {
    var ts: Date
    var tempC: Double
    /// False when the probe was somewhere else. Kept, because the engine needs
    /// every reading to pick the cook up again.
    var isMeat: Bool?
}

// MARK: - CookRecord

@Model
final class CookRecord {

    @Attribute(.unique) var id: UUID

    var profileId: String
    var profileLabel: String
    var donenessId: String
    var donenessLabel: String
    var cookMethod: String      // CookMethod.rawValue
    var thicknessM: Double

    var startedAt: Date
    var endedAt: Date?
    var finalTempC: Double?
    var finalState: String      // CookState.rawValue

    /// JSON-encoded [TemperatureSamplePayload]. Use the `samples` accessor for type-safe access.
    var samplesData: Data

    var notes: String?

    // Added in 0.2. Optional, so existing stores migrate by themselves.

    /// Probe that measures this cook, to find it again after a relaunch.
    var probeID: UUID?
    /// When the user said they pulled it. Once the cook has ended, also when
    /// the engine noticed it by itself.
    var pulledAt: Date?
    /// When the user last put it back on the heat after a pull.
    var backOnHeatAt: Date?
    /// Peak a perfectly timed pull would have given (`CookFrame.idealPeakC`).
    var idealPeakC: Double?
    /// Whether the required log reduction was reached. Nil when none was needed.
    var isSafe: Bool?

    // MARK: Init

    init(
        id: UUID = UUID(),
        profileId: String,
        profileLabel: String,
        donenessId: String,
        donenessLabel: String,
        cookMethod: String,
        thicknessM: Double,
        startedAt: Date,
        endedAt: Date? = nil,
        finalTempC: Double? = nil,
        finalState: String,
        samplesData: Data,
        notes: String? = nil
    ) {
        self.id = id
        self.profileId = profileId
        self.profileLabel = profileLabel
        self.donenessId = donenessId
        self.donenessLabel = donenessLabel
        self.cookMethod = cookMethod
        self.thicknessM = thicknessM
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.finalTempC = finalTempC
        self.finalState = finalState
        self.samplesData = samplesData
        self.notes = notes
    }

    // MARK: Computed helpers

    /// Decoded sample array. Setter re-encodes in place; silently preserves existing data on decode failure.
    var samples: [TemperatureSamplePayload] {
        get {
            (try? JSONDecoder().decode([TemperatureSamplePayload].self, from: samplesData)) ?? []
        }
        set {
            samplesData = (try? JSONEncoder().encode(newValue)) ?? samplesData
        }
    }

    /// Wall-clock duration, available once endedAt is set.
    var duration: TimeInterval? {
        endedAt.map { $0.timeIntervalSince(startedAt) }
    }

    /// True while the cook is in progress (no end timestamp yet).
    var isActive: Bool { endedAt == nil }

    /// Reconstruct the engine configuration that started this cook.
    /// Returns nil if the saved profile/doneness no longer exists in the catalog.
    func makeConfig() -> CookConfig? {
        guard
            let profile = MeatProfiles.get(profileId),
            let doneness = profile.doneness.first(where: { $0.id == donenessId }),
            let method = CookMethod(rawValue: cookMethod)
        else { return nil }
        return CookConfig(profile: profile, doneness: doneness,
                          thicknessM: thicknessM, cookMethod: method)
    }
}

// MARK: - Scoring

extension CookRecord {
    /// Precision score for this cook, derived from its stored samples.
    /// Nil if there are no samples or the doneness left the catalog.
    /// Decodes the sample blob: cache the result rather than calling per frame.
    var score: CookScore? {
        guard let doneness = makeConfig()?.doneness else { return nil }
        return CookScore(samplesC: rawCurve.withoutSettling().map(\.tempC), doneness: doneness, idealPeakC: idealPeakC)
    }

    /// Smoothed temperature curve for drawing.
    func curve(maxPoints: Int) -> [CurvePoint] {
        var smooth: Double?
        return rawCurve.map { point in
            let value = smooth.map { $0 + (point.tempC - $0) * 0.4 } ?? point.tempC
            smooth = value
            return CurvePoint(tS: point.tS, tempC: value)
        }
        .withoutSettling()
        .thinned(to: maxPoints)
    }

    private var rawCurve: [CurvePoint] {
        samples.filter { $0.isMeat != false }.map { CurvePoint(tS: $0.ts.timeIntervalSinceReferenceDate, tempC: $0.tempC) }
    }
}

extension Array where Element == CurvePoint {
    /// Drops the start where a warm probe was still settling into cold meat.
    func withoutSettling() -> [CurvePoint] {
        guard let first else { return self }
        let settling = prefix { $0.tS - first.tS < 600 }
        guard let coldest = settling.indices.min(by: { self[$0].tempC < self[$1].tempC }),
              self[coldest].tempC < first.tempC - 1 else { return self }
        return Array(self[coldest...])
    }
}
