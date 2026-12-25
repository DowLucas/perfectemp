#if DEBUG
import Foundation
import PerfecTempEngine
import SwiftData
import UIKit

/// Debug-only simulated probe, so every screen can be reached without
/// hardware. Uses its own store and the same resume path as a real relaunch.
/// Never compiled into release.
///
/// Launch arguments:
///   -demoProbe YES              inject a connected fake probe
///   -demoScene cooking          start inside a cook: cooking, lost, moved, pull,
///                               late, rest, unsafe, done or result. Leave out
///                               for the start screen
///   -demoMeat beef_steak        profile for the scene
///   -demoDoneness medium_rare   doneness, default is the profile's own
///   -demoEta 450                seconds left to the pull in "cooking"
///   -demoSlip 10                the probe slides out of the meat after 10 s
///   -demoDisk YES               keep the cook when the app is killed. Launch
///                               again without a scene to pick it up
@MainActor
enum DemoMode {
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: "demoProbe") }

    private enum Scene: String { case cooking, lost, moved, pull, late, rest, unsafe, done, result }

    /// The same in every launch, so that a kept cook finds its probe again.
    private static let probeID = UUID(uuidString: "DE300000-0000-4000-8000-000000000001")!
    private static var scene: Scene? { UserDefaults.standard.string(forKey: "demoScene").flatMap(Scene.init) }
    private static var task: Task<Void, Never>?
    private static var backgroundTask = UIBackgroundTaskIdentifier.invalid

    // MARK: - Setup

    /// Fills the store before the coordinator looks for a cook to resume.
    static func seed(_ context: ModelContext) {
        guard isEnabled else { return }
        if UserDefaults.standard.bool(forKey: "demoDisk") {
            if scene == nil { return }
            try? context.delete(model: CookRecord.self)
        }
        let history: [(id: String, lateS: Double, daysAgo: Double)] = [
            ("beef_steak", 240, 11), ("beef_roast", 0, 8), ("beef_steak", -150, 6),
            ("chicken_breast", 60, 4), ("lamb_chop", 20, 2), ("beef_steak", 60, 1),
        ]
        for item in history {
            guard let config = config(item.id, nil) else { continue }
            let run = simulate(config, until: .result, lateS: item.lateS)
            context.insert(record(run, config, endingAt: .now - item.daysAgo * 86400, isFinished: true))
        }
        if let scene, let config = config(UserDefaults.standard.string(forKey: "demoMeat") ?? "beef_steak",
                                          UserDefaults.standard.string(forKey: "demoDoneness")) {
            context.insert(record(simulate(config, until: scene, lateS: 0), config, endingAt: .now, isFinished: false))
        }
        try? context.save()
    }

    static func start(_ coordinator: CookCoordinator) {
        guard isEnabled, task == nil else { return }
        let session = ProbeSession(id: probeID, name: "Demo probe")
        session.updateConnectionState(.connected)
        task = Task {
            // Let CoreBluetooth report its (unavailable) state first, then override.
            try? await Task.sleep(for: .milliseconds(300))
            coordinator.ble.isBluetoothOn = true
            coordinator.ble.add(session)
            coordinator.ble.onConnectionChange?(session)
            if scene == .result { return coordinator.finish() }
            if scene == .lost {
                session.updateConnectionState(.reconnecting)
                coordinator.ble.onConnectionChange?(session)
                return
            }
            await stream(session, coordinator)
        }
    }

    /// One reading a second. Without Bluetooth the app gets about 30 s in the
    /// background, enough to see an alert arrive on the Lock Screen.
    private static func stream(_ session: ProbeSession, _ coordinator: CookCoordinator) async {
        backgroundTask = UIApplication.shared.beginBackgroundTask {
            MainActor.assumeIsolated { UIApplication.shared.endBackgroundTask(backgroundTask) }
        }
        var tempC = coordinator.cook?.frame?.filteredC ?? 8
        var rateCPerS = (coordinator.cook?.frame?.rateCPerMin ?? 0) / 60
        var coastS = coast(coordinator.cook?.frame)
        let slipS = UserDefaults.standard.double(forKey: "demoSlip"), startedAt = Date()
        while !Task.isCancelled {
            if slipS > 0, Date().timeIntervalSince(startedAt) > slipS {
                tempC += (140 - tempC) / 60
            } else if let cook = coordinator.cook {
                let heating = heatingRate(cook.config) / 60
                if cook.isOnHeat { coastS = coast(cook.frame) }
                rateCPerS += cook.isOnHeat ? (heating - rateCPerS) / 20 : (-0.0006 - rateCPerS) / coastS
                tempC += rateCPerS
            }
            session.receive(tempC: tempC + Double.random(in: -0.04...0.04))
            try? await Task.sleep(for: .seconds(1))
        }
    }

    // MARK: - Simulated cooks

    private struct Run {
        var samples: [(tS: Double, tempC: Double)] = []
        var pulledAtS: Double?
        var idealPeakC: Double?
        var isSafe = true
    }

    private static func config(_ id: String, _ donenessID: String?) -> CookConfig? {
        guard let profile = MeatProfiles.get(id),
              let doneness = profile.doneness.first(where: { $0.id == donenessID ?? profile.defaultDonenessId }) else { return nil }
        return CookConfig(profile: profile, doneness: doneness, thicknessM: profile.defaultThicknessM, cookMethod: .oven)
    }

    /// °C per minute in an oven.
    private static func heatingRate(_ config: CookConfig) -> Double {
        min(2, max(0.45, 0.032 / config.thicknessM))
    }

    /// How long the core keeps climbing after the pull, so that a simulated
    /// cook peaks about where the engine says it will.
    private static func coast(_ frame: CookFrame?) -> Double {
        guard let frame, frame.rateCPerMin > 0.1 else { return 60 }
        return max(40, (frame.projectedPeakC - frame.filteredC) / (frame.rateCPerMin / 60))
    }

    /// Runs a cook every 5 s through a scratch engine until the scene is set.
    private static func simulate(_ config: CookConfig, until scene: Scene, lateS: Double) -> Run {
        let engine = CookEngine(config: config), rate = heatingRate(config) / 60, step = 5.0
        let etaS = UserDefaults.standard.double(forKey: "demoEta")
        var run = Run(), tempC = 8.0, velocity = 0.0, tS = 0.0, coastS = 60.0, readyS: Double?

        while tS < 12 * 3600 {
            let isPulled = run.pulledAtS != nil
            velocity += isPulled ? (-0.0006 - velocity) * step / coastS : (rate - velocity) * step / 400
            tempC += velocity * step
            tS += step
            let frame = engine.ingest(tS: tS, probeC: tempC + 0.05 * sin(tS * 1.7))
            run.samples.append((tS, tempC))
            run.isSafe = frame.allSafetySatisfied
            if !isPulled { run.idealPeakC = frame.idealPeakC }
            let eta = frame.etaToReadyS ?? .infinity
            if readyS == nil, frame.state == .pullNow || frame.state == .overshot { readyS = tS }
            let pastReady = readyS.map { tS - $0 }

            func pull() { run.pulledAtS = tS; coastS = coast(frame); engine.markPulled() }
            switch scene {
            case .cooking, .lost: if tS > 300, eta <= (etaS > 0 ? etaS : 452) { return run }
            case .moved: if tS > 300, eta <= (etaS > 0 ? etaS : 452) { return slipped(run, from: tempC) }
            case .pull: if pastReady != nil { return run }
            case .late: if frame.state == .overshot { return run }
            case .unsafe:
                if !isPulled, eta <= 480 { pull() }
                if let at = run.pulledAtS, tS - at >= 45 { return run }
            case .rest, .done, .result:
                if !isPulled, lateS < 0 ? eta <= -lateS : (pastReady ?? -1) >= lateS { pull() }
                if scene == .rest, let at = run.pulledAtS, tS - at >= 170 { return run }
                if frame.state == .done { return run }
            }
        }
        return run
    }

    /// The probe slides out of the meat into oven air.
    private static func slipped(_ run: Run, from meatC: Double) -> Run {
        var run = run
        let last = run.samples.last?.tS ?? 0
        for s in stride(from: 5.0, through: 120, by: 5) {
            run.samples.append((last + s, 140 + (meatC - 140) * exp(-s / 60)))
        }
        return run
    }

    private static func record(_ run: Run, _ config: CookConfig, endingAt end: Date, isFinished: Bool) -> CookRecord {
        let last = run.samples.last?.tS ?? 0
        func date(_ tS: Double) -> Date { end.addingTimeInterval(tS - last) }
        let record = CookRecordBuilder.makeActive(config: config, probeID: probeID, startedAt: date(0))
        record.samples = run.samples.map { .init(ts: date($0.tS), tempC: $0.tempC) }
        record.pulledAt = run.pulledAtS.map(date)
        if isFinished {
            record.endedAt = end
            record.idealPeakC = run.idealPeakC
            record.isSafe = config.doneness.minLogReduction.isEmpty ? nil : run.isSafe
            record.finalTempC = run.samples.last?.tempC
            record.finalState = CookState.done.rawValue
        }
        return record
    }
}
#endif
