import Combine
import Foundation
import Observation

// MARK: - Supporting types

enum ConnectionState {
    case disconnected
    case scanning
    case connecting
    case connected
    case reconnecting
}

struct TemperatureSample: Codable {
    /// Wall-clock timestamp of this reading.
    let ts: Date
    /// Core temperature in Celsius.
    let tempC: Double
}

// MARK: - ProbeSession

/// Observable runtime state for a single CXL001 probe connection.
///
/// All mutations are routed through `receive(_:)`, which must be called
/// from any queue — it dispatches to MainActor internally via the subject.
/// Consumers should read properties on the main thread (they are all @MainActor).
@Observable
@MainActor
final class ProbeSession {
    // MARK: Identity

    let id: UUID
    /// Peripheral advertising name, populated on first successful connect.
    var name: String?

    // MARK: Connection

    var connectionState: ConnectionState = .disconnected

    // MARK: Temperature

    var currentTempC: Double?

    /// Ring buffer capped at 1800 samples (~30 min at 1 Hz, ~45 min at 1.5 s cadence).
    private(set) var readings: [TemperatureSample] = []
    private static let maxReadings = 1800

    // MARK: Engine bridge

    /// Publish `(tS, tempC)` tuples so the cook engine can subscribe without
    /// taking a strong reference to this session. `tS` uses
    /// `Date.timeIntervalSinceReferenceDate` (seconds since 2001-01-01), matching
    /// the engine's expectation of a monotonic time-interval in seconds.
    nonisolated let temperaturePublisher = PassthroughSubject<(tS: TimeInterval, tempC: Double), Never>()

    // MARK: Init

    init(id: UUID, name: String? = nil) {
        self.id = id
        self.name = name
    }

    // MARK: Mutations

    /// Called by `ProbePeripheral` when a new notification arrives.
    /// Safe to call from any thread — MainActor hop is handled here.
    nonisolated func receive(tempC: Double) {
        let ts = Date()
        let tS = ts.timeIntervalSinceReferenceDate

        Task { @MainActor in
            self.currentTempC = tempC

            let sample = TemperatureSample(ts: ts, tempC: tempC)
            self.readings.append(sample)
            if self.readings.count > ProbeSession.maxReadings {
                self.readings.removeFirst()
            }

            // Publish after state is updated so subscribers see consistent values.
            self.temperaturePublisher.send((tS: tS, tempC: tempC))
        }
    }

    func updateConnectionState(_ state: ConnectionState) {
        connectionState = state
    }
}
