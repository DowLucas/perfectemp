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

// MARK: - ProbeSession

/// Observable runtime state for a single CXL001 probe connection.
///
/// All mutations are routed through `receive(tempC:)` on the main actor.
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

    // MARK: Engine bridge

    /// Called with every reading. `tS` is `Date.timeIntervalSinceReferenceDate`
    /// (seconds since 2001-01-01), the clock the engine and the records use.
    @ObservationIgnored var onReading: ((_ tS: TimeInterval, _ tempC: Double) -> Void)?

    // MARK: Init

    init(id: UUID, name: String? = nil) {
        self.id = id
        self.name = name
    }

    // MARK: Mutations

    /// Called by `ProbePeripheral` when a new notification arrives. Runs to the
    /// end in place: in the background, iOS may suspend the app right after.
    func receive(tempC: Double) {
        currentTempC = tempC
        onReading?(Date().timeIntervalSinceReferenceDate, tempC)
    }

    func updateConnectionState(_ state: ConnectionState) {
        connectionState = state
    }
}
