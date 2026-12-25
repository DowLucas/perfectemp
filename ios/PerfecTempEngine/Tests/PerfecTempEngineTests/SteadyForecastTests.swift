import XCTest
@testable import PerfecTempEngine

/// The time shown for the pull, over whole cooks with a probe that flickers by
/// 0.1 °C and an oven that switches on and off.
final class SteadyForecastTests: XCTestCase {
    private struct Shown { var tS: Double, atS: Double? }
    private struct Run { var pullS: Double, soonS: Double?, shown: [Shown] }

    /// Core of a slab heated from both sides, every 1.5 s.
    private func slab(minutes: Double, ovenC: Double, thicknessM: Double, doorAtMin: Double? = nil) -> [Double] {
        let cells = 12, dx = thicknessM / 2 / Double(cells), alpha = 1.35e-7, dt = 0.5
        var temps = Array(repeating: 7.0, count: cells + 1), core: [Double] = []
        for step in 0..<Int(minutes * 60 / dt) {
            let t = Double(step) * dt
            var air = ovenC + 9 * sin(2 * .pi * t / 420)
            if let door = doorAtMin, t > door * 60, t < door * 60 + 90 { air -= 70 }
            // A wet surface stays near the boiling point.
            let surface = min(air, 100 + (air - 100) * 0.15), old = temps
            for i in 1..<cells { temps[i] += alpha * dt / (dx * dx) * (old[i - 1] - 2 * old[i] + old[i + 1]) }
            temps[0] += 2 * alpha * dt / (dx * dx) * (old[1] - old[0])
            temps[cells] += 2 * alpha * dt / (dx * dx) * (old[cells - 1] - old[cells] + 25 * dx / 0.48 * (surface - old[cells]))
            if step % 3 == 0 { core.append(temps[0]) }
        }
        return core
    }

    private func cook(_ id: String, _ core: [Double], file: StaticString = #filePath, line: UInt = #line) throws -> Run {
        let profile = MeatProfiles.get(id)!
        let doneness = profile.doneness.first { $0.id == profile.defaultDonenessId }!
        let engine = CookEngine(config: CookConfig(profile: profile, doneness: doneness,
                                                   thicknessM: profile.defaultThicknessM, cookMethod: .oven))
        var steady = SteadyTime(), shown: [Shown] = [], soonS: Double?
        for (i, c) in core.enumerated() {
            let tS = Double(i + 1) * 1.5
            let reading = (c * 10).rounded() / 10 + [0, 0.1, 0, 0, 0.1, -0.1, 0.1][i % 7]
            let frame = engine.ingest(tS: tS, probeC: reading)
            if frame.state == .approachingPull && soonS == nil { soonS = tS }
            if frame.state == .pullNow || frame.state == .overshot { return Run(pullS: tS, soonS: soonS, shown: shown) }
            steady.follow(etaS: frame.etaToReadyS, nowS: tS)
            shown.append(Shown(tS: tS, atS: steady.atS))
        }
        XCTFail("never ready", file: file, line: line)
        throw XCTSkip()
    }

    private func cooks() throws -> [(String, Run)] {
        try [
            ("beef_steak", slab(minutes: 60, ovenC: 180, thicknessM: 0.035)),
            ("chicken_breast", slab(minutes: 80, ovenC: 200, thicknessM: 0.032, doorAtMin: 12)),
            ("beef_roast", slab(minutes: 220, ovenC: 150, thicknessM: 0.08, doorAtMin: 45)),
            ("chicken_leg_bone_in", slab(minutes: 130, ovenC: 190, thicknessM: 0.05, doorAtMin: 25)),
        ].map { ($0.0, try cook($0.0, $0.1)) }
    }

    func testTheShownTimeRarelyMoves() throws {
        for (id, run) in try cooks() {
            let times = run.shown.compactMap(\.atS)
            let moves = zip(times, times.dropFirst()).filter { $0 != $1 }.count
            XCTAssertLessThanOrEqual(moves, 10, id)
        }
    }

    func testATimeIsShownWithinTheFirstThirdAndStays() throws {
        for (id, run) in try cooks() {
            let first = try XCTUnwrap(run.shown.first { $0.atS != nil }, id)
            XCTAssertLessThan(first.tS, run.pullS / 3, id)
            XCTAssertFalse(run.shown.contains { $0.tS > first.tS && $0.atS == nil }, id)
        }
    }

    func testTheShownTimeIsRightWhenItMatters() throws {
        for (id, run) in try cooks() {
            for shown in run.shown where shown.tS > run.pullS - 600 {
                let left = run.pullS - shown.tS
                XCTAssertEqual(try XCTUnwrap(shown.atS), run.pullS, accuracy: 30 + left * 0.25, "\(id), \(Int(left)) s left")
            }
            XCTAssertEqual(run.pullS - (run.soonS ?? 0), 120, accuracy: 30, "\(id): the 2-minute alert")
        }
    }

    func testASteadyClimbIsForecastWithoutBias() {
        for method in [CookMethod.oven, .grill] {
            let profile = MeatProfiles.get("beef_steak")!
            let engine = CookEngine(config: CookConfig(profile: profile, doneness: profile.doneness[1],
                                                       thicknessM: profile.defaultThicknessM, cookMethod: method))
            var frame: CookFrame?
            for i in 1...600 { frame = engine.ingest(tS: Double(i) * 1.5, probeC: 8 + Double(i) * 0.025) }
            // 1 °C a minute.
            let expectedS = (frame!.pullCoreC - 23) * 60
            XCTAssertEqual(frame!.etaToReadyS ?? 0, expectedS, accuracy: expectedS * 0.02, method.rawValue)
        }
    }

    func testAProbeAlreadyNearlyThereGetsATimeAtOnce() {
        var steady = SteadyTime()
        for i in 0..<10 { steady.follow(etaS: 200 - Double(i), nowS: Double(i)) }
        XCTAssertEqual(steady.atS ?? 0, 200, accuracy: 0.01)
    }

    func testNoForecastShowsNoTime() {
        var steady = SteadyTime()
        for i in 0..<100 { steady.follow(etaS: 600 - Double(i), nowS: Double(i)) }
        XCTAssertNotNil(steady.atS)
        steady.follow(etaS: nil, nowS: 101)
        XCTAssertNil(steady.atS)
    }
}
