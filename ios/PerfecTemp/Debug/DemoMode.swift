#if DEBUG
import Foundation

/// Debug-only simulated probe so the cook UI can be exercised without
/// hardware (simulator, screenshots, UI work). Never compiled into release.
///
/// Launch arguments:
///   -demoProbe YES            inject a connected fake probe running a cook curve
///   -demoMeat beef_steak      skip setup: start this profile at its default doneness
///   -demoTab history          open on the History tab
///   -demoAutoFinish YES       end the cook and show the summary once it is done
@MainActor
enum DemoMode {
    static var isProbeEnabled: Bool { UserDefaults.standard.bool(forKey: "demoProbe") }
    static var meatID: String? { UserDefaults.standard.string(forKey: "demoMeat") }
    static var opensHistory: Bool { UserDefaults.standard.string(forKey: "demoTab") == "history" }
    static var autoFinish: Bool { UserDefaults.standard.bool(forKey: "demoAutoFinish") }

    private static var task: Task<Void, Never>?

    /// Simulated cook: steady climb past a medium-rare pull, a
    /// carryover crest, then a slow rest decline that flattens out.
    private enum Curve {
        static let startC = 30.0
        static let climbCPerS = 0.1          // slow enough that the engine's filter lag stays inside its plausibility gate
        static let coastFromC = 54.2
        static let coastDurationS = 20.0
        static let restCPerS = -0.012
        static let restDurationS = 40.0
        static let noiseC = 0.04
    }

    static func installProbeIfRequested(into ble: BLEManager) {
        guard isProbeEnabled, task == nil else { return }
        let session = ProbeSession(id: UUID(), name: "Demo Probe")
        session.updateConnectionState(.connected)

        task = Task {
            // Let CoreBluetooth report its (unavailable) state first, then override.
            try? await Task.sleep(for: .milliseconds(600))
            ble.isBluetoothOn = true
            ble.sessions[session.id] = session

            var tempC = Curve.startC
            var coastElapsed: Double?
            while !Task.isCancelled {
                let velocity: Double
                if let elapsed = coastElapsed {
                    if elapsed < Curve.coastDurationS {
                        let f = elapsed / Curve.coastDurationS
                        velocity = Curve.climbCPerS + (Curve.restCPerS - Curve.climbCPerS) * f
                    } else if elapsed < Curve.coastDurationS + Curve.restDurationS {
                        velocity = Curve.restCPerS
                    } else {
                        velocity = 0
                    }
                    coastElapsed = elapsed + 1
                } else {
                    velocity = Curve.climbCPerS
                    if tempC >= Curve.coastFromC { coastElapsed = 0 }
                }
                tempC += velocity
                session.receive(tempC: tempC + Double.random(in: -Curve.noiseC...Curve.noiseC))
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
#endif
