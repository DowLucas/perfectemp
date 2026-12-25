import Foundation
import PerfecTempEngine

struct CookRecordBuilder {

    /// Build a freshly-started, in-progress record (endedAt == nil).
    /// Insert into a `ModelContext` immediately so it survives app termination.
    static func makeActive(config: CookConfig, probeID: UUID?, startedAt: Date = Date()) -> CookRecord {
        let record = CookRecord(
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
        record.probeID = probeID
        return record
    }
}
