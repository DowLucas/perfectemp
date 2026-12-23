import Foundation
import PerfecTempEngine

struct CookRecordBuilder {

    /// Build a freshly-started, in-progress record (endedAt == nil).
    /// Insert into a `ModelContext` immediately so it survives app termination.
    static func makeActive(config: CookConfig, startedAt: Date = Date()) -> CookRecord {
        CookRecord(
            profileId: config.profile.id,
            profileLabel: config.profile.label,
            donenessId: config.doneness.id,
            donenessLabel: config.doneness.label,
            cookMethod: config.cookMethod.rawValue,
            thicknessM: config.thicknessM,
            startedAt: startedAt,
            endedAt: nil,
            finalTempC: nil,
            finalState: CookState.heating.rawValue,
            samplesData: Data("[]".utf8)
        )
    }

    /// Build a `CookRecord` ready for `modelContext.insert()`.
    /// - Parameters:
    ///   - config: The cook configuration used for the session.
    ///   - samples: Raw time-stamped temperature readings from the session.
    ///   - finalFrame: The last `CookFrame` emitted by the engine, if available.
    ///   - startedAt: Session start time.
    static func make(
        config: CookConfig,
        samples: [(ts: Date, tempC: Double)],
        finalFrame: CookFrame?,
        startedAt: Date
    ) -> CookRecord {

        let payloads = samples.map { TemperatureSamplePayload(ts: $0.ts, tempC: $0.tempC) }
        let samplesData = (try? JSONEncoder().encode(payloads)) ?? Data()

        let finalState = finalFrame?.state.rawValue ?? CookState.done.rawValue
        let finalTempC = finalFrame.map { $0.filteredC }
        let endedAt: Date = samples.last?.ts ?? Date()

        return CookRecord(
            profileId: config.profile.id,
            profileLabel: config.profile.label,
            donenessId: config.doneness.id,
            donenessLabel: config.doneness.label,
            cookMethod: config.cookMethod.rawValue,
            thicknessM: config.thicknessM,
            startedAt: startedAt,
            endedAt: endedAt,
            finalTempC: finalTempC,
            finalState: finalState,
            samplesData: samplesData
        )
    }
}
