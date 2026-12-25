import CoreBluetooth
import Foundation
import Observation

/// Scanning, connecting and reconnecting for CXL001 probes.
///
/// Reconnecting relies on `connect` never timing out: a request made when a
/// probe drops stays open inside iOS, also while the app is suspended, and
/// wakes the app when the probe is back. A timer would not run in the
/// background. State restoration does the same after iOS ends the app.
@Observable
@MainActor
final class BLEManager: NSObject {
    // MARK: - Public state

    var isBluetoothOn: Bool = false
    /// The user or a device policy refused Bluetooth for this app.
    private(set) var isDenied = false
    private(set) var isScanning: Bool = false
    /// Keyed by `CBPeripheral.identifier`.
    var sessions: [UUID: ProbeSession] = [:]

    var connectedSession: ProbeSession? {
        sessions.values.first { $0.connectionState == .connected }
    }

    /// A probe connected or dropped.
    @ObservationIgnored var onConnectionChange: ((ProbeSession) -> Void)?
    /// A probe sent a reading.
    @ObservationIgnored var onReading: ((_ probeID: UUID, _ tS: TimeInterval, _ tempC: Double) -> Void)?

    // MARK: - Private

    @ObservationIgnored private var central: CBCentralManager!
    @ObservationIgnored private var peripherals: [UUID: ProbePeripheral] = [:]
    @ObservationIgnored private var failedConnects: [UUID: Int] = [:]
    /// Probe of the running cook. While it is known there is no need to scan.
    @ObservationIgnored private var followedProbeID: UUID?
    @ObservationIgnored private var isPaused = false

    /// Failed attempts are retried at once a few times, then slowly.
    private static let quickRetries = 5
    private static let slowRetryDelayS = 5

    // MARK: - Init

    override init() {
        super.init()
        central = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [CBCentralManagerOptionRestoreIdentifierKey: "com.perfectemp.ble.central"]
        )
    }

    // MARK: - Public API

    /// Keeps hold of the probe a cook is using, across app launches.
    func follow(_ probeID: UUID?) {
        followedProbeID = probeID
        guard central.state == .poweredOn else { return }
        adoptFollowedProbe()
        connectAll()
        updateScanning()
    }

    /// Without a cook there is no reason to use the radio in the background.
    func pause() {
        guard !isPaused, followedProbeID == nil else { return }
        isPaused = true
        for wrapper in peripherals.values { central.cancelPeripheralConnection(wrapper.peripheral) }
        updateScanning()
    }

    func resume() {
        guard isPaused else { return }
        isPaused = false
        guard central.state == .poweredOn else { return }
        connectAll()
        updateScanning()
    }

    // MARK: - Internal helpers

    private func updateScanning() {
        let isFollowing = followedProbeID.map { peripherals[$0] != nil } ?? false
        let shouldScan = central.state == .poweredOn && !isPaused && connectedSession == nil && !isFollowing
        if shouldScan && !central.isScanning {
            central.scanForPeripherals(withServices: [CXLProtocol.serviceUUID],
                                       options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        } else if !shouldScan && central.isScanning {
            central.stopScan()
        }
        isScanning = shouldScan
    }

    private func track(_ peripheral: CBPeripheral, name: String?) {
        let id = peripheral.identifier
        guard peripherals[id] == nil else { return }
        let session = sessions[id] ?? ProbeSession(id: id, name: name)
        add(session)
        peripherals[id] = ProbePeripheral(peripheral: peripheral, session: session)
    }

    /// Internal so the simulated probe in debug builds takes the same path.
    func add(_ session: ProbeSession) {
        let id = session.id
        session.onReading = { [weak self] tS, tempC in self?.onReading?(id, tS, tempC) }
        sessions[id] = session
    }

    private func adoptFollowedProbe() {
        guard let id = followedProbeID, peripherals[id] == nil,
              let known = central.retrievePeripherals(withIdentifiers: [id]).first else { return }
        track(known, name: known.name)
    }

    private func connectAll() {
        for (id, wrapper) in peripherals {
            if wrapper.peripheral.state == .connected {
                didConnect(id)
            } else {
                connect(id)
            }
        }
    }

    private func connect(_ id: UUID, afterS delayS: Int = 0) {
        guard !isPaused, central.state == .poweredOn, let wrapper = peripherals[id] else { return }
        if sessions[id]?.connectionState != .reconnecting { sessions[id]?.updateConnectionState(.connecting) }
        // The system does the waiting: a timer of our own stops when suspended.
        central.connect(wrapper.peripheral, options: delayS > 0 ? [CBConnectPeripheralOptionStartDelayKey: delayS] : nil)
    }

    private func didConnect(_ id: UUID) {
        guard let session = sessions[id], let wrapper = peripherals[id] else { return }
        failedConnects[id] = 0
        session.updateConnectionState(.connected)
        wrapper.peripheral.discoverServices([CXLProtocol.serviceUUID])
        updateScanning()
        onConnectionChange?(session)
    }

    private func didDrop(_ id: UUID) {
        guard let session = sessions[id] else { return }
        session.updateConnectionState(isPaused ? .disconnected : .reconnecting)
        onConnectionChange?(session)
        updateScanning()
    }

    private func retry(_ id: UUID) {
        let failures = (failedConnects[id] ?? 0) + 1
        failedConnects[id] = failures
        connect(id, afterS: failures > Self.quickRetries ? Self.slowRetryDelayS : 0)
    }
}

// MARK: - CBCentralManagerDelegate

// The manager is created with the main queue, so every callback is already on
// the main actor. Handling them in place keeps their order, and makes sure the
// work is done before iOS suspends the app again.
extension BLEManager: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            isBluetoothOn = central.state == .poweredOn
            isDenied = central.state == .unauthorized
            guard isBluetoothOn else {
                isScanning = false
                // iOS drops every connection without telling us one by one.
                for (id, session) in sessions where session.connectionState == .connected { didDrop(id) }
                // Below `poweredOff` every peripheral object becomes invalid.
                if central.state != .poweredOff { peripherals = [:] }
                return
            }
            adoptFollowedProbe()
            connectAll()
            updateScanning()
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        MainActor.assumeIsolated {
            guard peripherals[peripheral.identifier] == nil else { return }
            track(peripheral, name: peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            connect(peripheral.identifier)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated { didConnect(peripheral.identifier) }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            didDrop(peripheral.identifier)
            retry(peripheral.identifier)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        MainActor.assumeIsolated {
            didDrop(peripheral.identifier)
            connect(peripheral.identifier)
        }
    }

    /// iOS relaunched the app for Bluetooth. Connecting waits for `poweredOn`.
    nonisolated func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        MainActor.assumeIsolated {
            for peripheral in dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? [] {
                track(peripheral, name: peripheral.name)
                sessions[peripheral.identifier]?.updateConnectionState(.reconnecting)
            }
        }
    }
}
