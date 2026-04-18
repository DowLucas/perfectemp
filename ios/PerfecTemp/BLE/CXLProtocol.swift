import CoreBluetooth
import Foundation

/// Static constants and pure decoding logic for the CXL001 BLE thermometer.
///
/// The probe sends ASCII temperature strings on a single notify characteristic —
/// no handshake, no auth. Example: "d28.1" → 28.1 °C.
enum CXLProtocol {
    // MARK: - UUIDs

    static let serviceUUID = CBUUID(string: "18424398-7cbc-11e9-8f9e-2a86e4085a59")
    static let characteristicUUID = CBUUID(string: "772ae377-b3d2-ff8e-1042-5481d1e03456")

    // MARK: - Decoder

    /// Decode a raw BLE notification value into a Celsius temperature.
    ///
    /// The probe sends ASCII text, e.g. `d28.1`. Leading non-numeric characters
    /// (the `d` prefix and any whitespace) are stripped before parsing.
    ///
    /// - Parameter data: Raw bytes from `CBCharacteristic.value`.
    /// - Returns: Temperature in °C, or `nil` if the data cannot be parsed.
    static func decodeTemp(_ data: Data) -> Double? {
        guard let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            return nil
        }

        // Strip leading characters that are not part of a floating-point literal.
        // Handles "d28.1", "d-5.0", and any future prefix variations.
        let stripped = raw.drop(while: { !$0.isNumber && $0 != "-" && $0 != "." })

        guard let temp = Double(stripped), !temp.isNaN, !temp.isInfinite else {
            return nil
        }

        // Sanity bounds: the probe can't physically read outside this range.
        guard temp > -50, temp < 300 else {
            return nil
        }

        return temp
    }
}
