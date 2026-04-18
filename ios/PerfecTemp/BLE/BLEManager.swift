import CoreBluetooth
import Foundation
import Observation

/// Manages scanning, connection, and reconnection for up to 6 CXL001 probes.
///
/// State restoration key `com.perfectemp.ble.central` lets iOS hand the manager
/// back to the app after a background wake or relaunch.
///
/// Reconnection follows exponential backoff matching the TypeScript probe-store:
///   delay = min(30 s, 2^(attempt - 1) seconds), up to 20 attempts.
///   Reset on successful reconnect. Skipped entirely on user-initiated disconnect.
@Observable
@MainActor
final class BLEManager: NSObject {
    // MARK: - Public state

    var isBluetoothOn: Bool = false
    var isScanning: Bool = false
    /// Keyed by `CBPeripheral.identifier`.
    var sessions: [UUID: ProbeSession] = [:]

    // MARK: - Private

    private var central: CBCentralManager!
    /// Map peripheral identifier → wrapper so we can route delegate callbacks.
    private var peripherals: [UUID: ProbePeripheral] = [:]
    /// Tracks per-peripheral reconnect state.
    private var reconnectState: [UUID: ReconnectContext] = [:]

    private struct ReconnectContext {
        var attempts: Int = 0
        var task: Task<Void, Never>? = nil
        var intentionalDisconnect: Bool = false
    }

    private static let maxReconnectAttempts = 20
    private static let maxReconnectDelay: TimeInterval = 30

    // MARK: - Init

    override init() {
        super.init()
        // CBCentralManager must be created on the main thread for state-restoration callbacks.
        central = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [CBCentralManagerOptionRestoreIdentifierKey: "com.perfectemp.ble.central"]
        )
    }

    // MARK: - Public API

    func startScan() {
        guard central.state == .poweredOn, !isScanning else { return }
        central.scanForPeripherals(
            withServices: [CXLProtocol.serviceUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
        isScanning = true
    }

    func stopScan() {
        guard isScanning else { return }
        central.stopScan()
        isScanning = false
    }

    /// Initiates connection to a previously discovered probe.
    func connect(_ probeID: UUID) {
        guard let wrapper = peripherals[probeID] else { return }
        reconnectState[probeID]?.intentionalDisconnect = false
        sessions[probeID]?.updateConnectionState(.connecting)
        central.connect(wrapper.peripheral, options: nil)
    }

    /// User-initiated disconnect — suppresses all subsequent auto-reconnect.
    func disconnect(_ probeID: UUID) {
        guard let wrapper = peripherals[probeID] else { return }
        var ctx = reconnectState[probeID] ?? ReconnectContext()
        ctx.intentionalDisconnect = true
        ctx.task?.cancel()
        ctx.task = nil
        ctx.attempts = 0
        reconnectState[probeID] = ctx

        central.cancelPeripheralConnection(wrapper.peripheral)
        sessions[probeID]?.updateConnectionState(.disconnected)
    }

    // MARK: - Internal helpers

    private func handleDisconnect(peripheralID: UUID, error: Error?) {
        guard var ctx = reconnectState[peripheralID] else { return }

        if ctx.intentionalDisconnect {
            sessions[peripheralID]?.updateConnectionState(.disconnected)
            return
        }

        sessions[peripheralID]?.updateConnectionState(.reconnecting)
        scheduleReconnect(peripheralID: peripheralID, ctx: &ctx)
        reconnectState[peripheralID] = ctx
    }

    private func scheduleReconnect(peripheralID: UUID, ctx: inout ReconnectContext) {
        guard ctx.attempts < BLEManager.maxReconnectAttempts else {
            sessions[peripheralID]?.updateConnectionState(.disconnected)
            return
        }

        // Backoff: delay = min(30s, 2^attempt) where attempt is 0-based.
        // Matches TS: delay = min(1000 * 2^(attempt - 1), 30000) with attempt 1-based.
        let delay = min(pow(2.0, Double(ctx.attempts)), BLEManager.maxReconnectDelay)
        ctx.attempts += 1

        ctx.task?.cancel()
        ctx.task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            await MainActor.run {
                self.doReconnect(peripheralID: peripheralID)
            }
        }
    }

    private func doReconnect(peripheralID: UUID) {
        guard let ctx = reconnectState[peripheralID],
              !ctx.intentionalDisconnect,
              let wrapper = peripherals[peripheralID]
        else { return }

        // If BT is off, keep state as reconnecting — we'll retry when it comes back.
        guard central.state == .poweredOn else { return }
        central.connect(wrapper.peripheral, options: nil)
    }

    private func resetReconnect(peripheralID: UUID) {
        reconnectState[peripheralID]?.task?.cancel()
        reconnectState[peripheralID]?.task = nil
        reconnectState[peripheralID]?.attempts = 0
    }
}

// MARK: - CBCentralManagerDelegate

extension BLEManager: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            self.isBluetoothOn = central.state == .poweredOn
            if central.state != .poweredOn {
                self.isScanning = false
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let id = peripheral.identifier
        Task { @MainActor in
            // Ignore already-tracked peripherals.
            guard self.peripherals[id] == nil else { return }

            let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
            let session = ProbeSession(id: id, name: name)
            let wrapper = ProbePeripheral(peripheral: peripheral, session: session)

            self.sessions[id] = session
            self.peripherals[id] = wrapper
            self.reconnectState[id] = ReconnectContext()

            session.updateConnectionState(.connecting)
            central.connect(peripheral, options: nil)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didConnect peripheral: CBPeripheral
    ) {
        let id = peripheral.identifier
        Task { @MainActor in
            self.resetReconnect(peripheralID: id)
            self.sessions[id]?.updateConnectionState(.connected)
            // Kick off GATT discovery; the delegate on ProbePeripheral handles the rest.
            peripheral.discoverServices([CXLProtocol.serviceUUID])
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        let id = peripheral.identifier
        Task { @MainActor in
            self.handleDisconnect(peripheralID: id, error: error)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        let id = peripheral.identifier
        Task { @MainActor in
            self.handleDisconnect(peripheralID: id, error: error)
        }
    }

    /// State restoration: re-adopt any peripherals the system was tracking.
    nonisolated func centralManager(
        _ central: CBCentralManager,
        willRestoreState dict: [String: Any]
    ) {
        guard let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] else {
            return
        }
        Task { @MainActor in
            for peripheral in restored {
                let id = peripheral.identifier
                guard self.peripherals[id] == nil else { continue }

                let session = ProbeSession(id: id, name: peripheral.name)
                let wrapper = ProbePeripheral(peripheral: peripheral, session: session)
                self.sessions[id] = session
                self.peripherals[id] = wrapper
                self.reconnectState[id] = ReconnectContext()

                // Re-subscribe if already connected (e.g., background wake).
                if peripheral.state == .connected {
                    session.updateConnectionState(.connected)
                    peripheral.discoverServices([CXLProtocol.serviceUUID])
                } else {
                    session.updateConnectionState(.reconnecting)
                    central.connect(peripheral, options: nil)
                }
            }
        }
    }
}
