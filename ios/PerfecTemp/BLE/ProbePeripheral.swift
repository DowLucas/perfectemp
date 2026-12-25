import CoreBluetooth
import Foundation

/// Wraps a single `CBPeripheral` and drives the GATT discovery + notification
/// subscription for the CXL001 protocol.
///
/// Lifecycle: create one instance per discovered peripheral, assign as its
/// delegate, then call `CBCentralManager.connect(_:options:)`. The wrapper
/// handles service discovery → characteristic discovery → setNotifyValue(true)
/// automatically, and forwards decoded temperatures to the owning `ProbeSession`.
final class ProbePeripheral: NSObject {
    // MARK: Properties

    let peripheral: CBPeripheral

    /// Held weakly to avoid a retain cycle; BLEManager owns the session.
    weak var session: ProbeSession?

    // MARK: Init

    init(peripheral: CBPeripheral, session: ProbeSession) {
        self.peripheral = peripheral
        self.session = session
        super.init()
        peripheral.delegate = self
    }

    // MARK: Internal

    private var targetCharacteristic: CBCharacteristic?
}

// MARK: - CBPeripheralDelegate

extension ProbePeripheral: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            print("[ProbePeripheral] Service discovery error for \(peripheral.identifier): \(error)")
            return
        }

        guard let services = peripheral.services else { return }

        for service in services where service.uuid == CXLProtocol.serviceUUID {
            peripheral.discoverCharacteristics([CXLProtocol.characteristicUUID], for: service)
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        if let error {
            print("[ProbePeripheral] Characteristic discovery error for \(peripheral.identifier): \(error)")
            return
        }

        guard let characteristics = service.characteristics else { return }

        for char in characteristics where char.uuid == CXLProtocol.characteristicUUID {
            targetCharacteristic = char
            peripheral.setNotifyValue(true, for: char)
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        if let error {
            print("[ProbePeripheral] Notify enable error for \(peripheral.identifier): \(error)")
        }
        // No additional action needed — the probe starts streaming immediately.
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard error == nil,
              characteristic.uuid == CXLProtocol.characteristicUUID,
              let data = characteristic.value,
              let tempC = CXLProtocol.decodeTemp(data)
        else { return }

        // CoreBluetooth calls back on the main queue (see BLEManager).
        MainActor.assumeIsolated { session?.receive(tempC: tempC) }
    }
}
