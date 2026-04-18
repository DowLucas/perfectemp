import Foundation
import SwiftData

// MARK: - TemperatureSamplePayload
// Lightweight Codable DTO — intentionally decoupled from the BLE layer's TemperatureSample.

struct TemperatureSamplePayload: Codable {
    var ts: Date
    var tempC: Double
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
}
